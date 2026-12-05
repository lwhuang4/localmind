import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/chat_background_service_provider.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/core/services/chat_background_service.dart';
import 'package:localmind/features/chat/data/chat_service.dart';
import 'package:localmind/features/chat/data/models/chat_parameters.dart';
import 'package:localmind/features/chat/data/models/message.dart' show Message;
import 'package:localmind/features/chat/data/token_rate_calibration.dart';
import 'package:localmind/features/chat/data/tools/tool_definition.dart';
import 'package:localmind/features/chat/data/tools/tool_registry.dart';
import 'package:localmind/features/chat/providers/chat_mcp_providers.dart';
import 'package:localmind/features/chat/providers/chat_notifier.dart';
import 'package:localmind/features/chat/providers/chat_params_providers.dart';
import 'package:localmind/features/chat/providers/chat_service_providers.dart';
import 'package:localmind/features/chat/providers/generation_session.dart';
import 'package:localmind/features/chat/providers/model_selection_providers.dart';

import 'package:localmind/features/chat/providers/tooling_providers.dart';
import 'package:localmind/features/chat/utils/tool_turns.dart';
import 'package:localmind/features/chat/providers/turn_instruction_provider.dart';
import 'package:localmind/features/conversations/data/models/conversation.dart';
import 'package:localmind/features/conversations/providers/conversation_providers.dart'
    as conv;
import 'package:localmind/features/servers/data/models/server.dart';
import 'package:localmind/features/servers/providers/server_providers.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/voice_mode/providers/voice_mode_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _ControllableChatService chatService;
  late _TestChatBackgroundService bgService;
  late _TestMcpToolProvider mcpTools;
  late ProviderContainer container;
  late _BackgroundTestChatNotifier notifier;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    chatService = _ControllableChatService();
    bgService = _TestChatBackgroundService();
    mcpTools = _TestMcpToolProvider();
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
        chatProvider.overrideWith(_BackgroundTestChatNotifier.new),
        chatServiceProvider.overrideWithValue(chatService),
        chatServiceFactoryProvider.overrideWithValue((_) => chatService),
        chatParamsProvider.overrideWithValue(ChatParameters.defaults()),
        chatMcpConfigProvider.overrideWith(_DisabledMcpNotifier.new),
        toolRegistryProvider.overrideWithValue(
          ToolRegistry(providers: [mcpTools]),
        ),
        chatBackgroundServiceProvider.overrideWithValue(bgService),
        settingsProvider.overrideWith(_TestSettingsNotifier.new),
        voiceModeProvider.overrideWith(_IdleVoiceModeNotifier.new),
        conv.conversationsProvider.overrideWith(_FakeConversationsNotifier.new),
      ],
    );
    await container.read(conv.conversationsProvider.future);
    notifier =
        container.read(chatProvider.notifier) as _BackgroundTestChatNotifier;
  });

  tearDown(() => container.dispose());

  Future<void> startReplyInA() async {
    await notifier.loadConversation(_conversationA);
    await notifier.continueFromMessage('a-assistant');
    await _pump();
    expect(chatService.controllers, hasLength(1));
    chatService.emit('Hello');
    await _pump();
  }

  test('a one-reply instruction reaches only the next request', () async {
    String systemOf(List<Message> request) => request
        .where((m) => m.role == MessageRole.system)
        .map((m) => m.content)
        .join('\n');

    await notifier.loadConversation(_conversationA);
    container.read(turnInstructionProvider.notifier).set('Answer in French');

    await notifier.sendMessage('First');
    await _pump();
    expect(chatService.requests, hasLength(1));
    expect(
      systemOf(chatService.requests.single),
      contains('For this reply only: Answer in French'),
    );
    expect(container.read(turnInstructionProvider), isNull);
    chatService.emit('Bonjour');
    await chatService.finish();
    await _pump();

    await notifier.sendMessage('Second');
    await _pump();
    expect(chatService.requests, hasLength(2));
    expect(systemOf(chatService.requests.last), isNot(contains('French')));
    await chatService.finish();
    await _pump();
  });

  for (final retry in [false, true]) {
    test(
      'MCP tool results and final reply survive ${retry ? 'retry' : 'send'}',
      () async {
        await notifier.loadConversation(_conversationA);
        container.read(chatMcpConfigProvider.notifier).setEnabled(true);
        if (retry) {
          await notifier.retryMessage('a-assistant');
        } else {
          await notifier.sendMessage('Check my tools.');
        }
        chatService.emitToolResult('first_tool', 'First result');
        chatService.emitToolResult('second_tool', 'Second result');
        await chatService.finish();
        await _pump();

        final conversations =
            container.read(conv.conversationsProvider.notifier)
                as _FakeConversationsNotifier;
        expect(conversations.countedPrompts, isEmpty);
        expect(chatService.controllers, hasLength(2));
        final followUp = chatService.requests.last;
        final callTurn = followUp.singleWhere(
          (message) => message.toolCalls != null,
        );
        final results = followUp.where(
          (message) => message.role == MessageRole.tool,
        );
        expect(results.map((message) => message.content), [
          'First result',
          'Second result',
        ]);
        expect(
          results.map((message) => message.toolCallId),
          callTurn.toolCalls!.map((call) => call.id),
        );

        chatService.emit('Here is the answer.');
        await chatService.finish();
        await _pump();

        final state = container.read(chatProvider);
        expect(state.isStreaming, isFalse);
        expect(state.messages.last.content, 'Here is the answer.');
        expect(conversations.countedPrompts, [_conversationA.id]);
        expect(
          notifier.saved
              .lastWhere((message) => message.id == callTurn.id)
              .toolCalls,
          hasLength(2),
        );
        await notifier.sendMessage('Follow-up question.');
        expect(
          chatService.requests.last.map((message) => message.content),
          contains('Here is the answer.'),
        );
        await chatService.finish();
        await _pump();
      },
    );
  }

  test(
    'tool follow-ups offer the tools again so a model can chain calls',
    () async {
      Future<void> approveAll() async {
        for (var i = 0; i < 5; i++) {
          await _pump();
          if (container.read(chatProvider).pendingToolApproval != null) {
            notifier.approveTool(true);
          }
        }
      }

      void emitCall(Map<String, dynamic> args) {
        chatService.controllers.last.add(
          ChatResponse(
            type: ChatResponseType.toolCall,
            toolCall: ToolCallData(tool: 'lookup', arguments: args),
          ),
        );
      }

      await notifier.loadConversation(_conversationA);
      mcpTools.enabled = true;
      container.read(chatMcpConfigProvider.notifier).setEnabled(true);
      await notifier.sendMessage('Look two things up, then read one.');
      await _pump();

      // Two calls to the same tool at once: both run.
      emitCall({'q': 'a'});
      emitCall({'q': 'b'});
      await chatService.finish();
      await approveAll();
      expect(mcpTools.executed, ['lookup', 'lookup']);
      expect(chatService.controllers, hasLength(2));
      expect(chatService.offeredTools[1], isNotEmpty);

      // The follow-up calls a tool again; it runs and the loop continues.
      emitCall({'q': 'c'});
      await chatService.finish();
      await approveAll();
      expect(mcpTools.executed, hasLength(3));
      expect(chatService.controllers, hasLength(3));
      expect(chatService.offeredTools[2], isNotEmpty);

      chatService.emit('Done.');
      await chatService.finish();
      await _pump();
      final state = container.read(chatProvider);
      expect(state.isStreaming, isFalse);
      expect(state.messages.last.content, 'Done.');
    },
  );

  test('an always-allowed tool runs without asking until removed', () async {
    await notifier.loadConversation(_conversationA);
    mcpTools.enabled = true;
    container.read(chatMcpConfigProvider.notifier).setEnabled(true);
    await notifier.sendMessage('Check my calendar.');
    await _pump();

    void emitCall(int n) => chatService.controllers.last.add(
      ChatResponse(
        type: ChatResponseType.toolCall,
        toolCall: ToolCallData(tool: 'lookup', arguments: {'n': n}),
      ),
    );

    // Two calls; the user approves the first with the box ticked, which
    // the chat screen turns into allowToolAlways + approveTool(true).
    emitCall(1);
    emitCall(2);
    await chatService.finish();
    await _pump();
    expect(container.read(chatProvider).pendingToolApproval, isNotNull);
    container.read(settingsProvider.notifier).allowToolAlways('lookup');
    notifier.approveTool(true);
    await _pump();
    await _pump();
    // The queued second call ran without a prompt.
    expect(mcpTools.executed, ['lookup', 'lookup']);
    expect(container.read(chatProvider).pendingToolApproval, isNull);

    // The next round's call runs without asking.
    emitCall(3);
    await chatService.finish();
    await _pump();
    await _pump();
    expect(mcpTools.executed, hasLength(3));
    expect(container.read(chatProvider).pendingToolApproval, isNull);

    // Removed in Settings: asked again.
    container.read(settingsProvider.notifier).removeAllowedTool('lookup');
    emitCall(4);
    await chatService.finish();
    await _pump();
    expect(container.read(chatProvider).pendingToolApproval, isNotNull);
    expect(mcpTools.executed, hasLength(3));
    notifier.approveTool(false);
    await _pump();
  });

  test('a reply that searched and read pages ends with its sources', () async {
    await notifier.loadConversation(_conversationA);
    mcpTools
      ..enabled = true
      ..names = ['web.search', 'web.fetch']
      ..respond = (name, args) => switch ((name, args['q'] ?? args['url'])) {
        ('web.search', 'a') =>
          '[1] Apple Sleep — https://support.apple.com/108906 — Use Sleep\n'
              '[2] Apple Support — https://support.apple.com/ — Help',
        ('web.search', _) =>
          '[1] Apple Sleep — https://support.apple.com/108906 — Use Sleep\n'
              '[3] Review — https://example.com/sleep — Hands-on',
        ('web.fetch', 'https://support.apple.com/108906') =>
          '[1] Apple Sleep — https://support.apple.com/108906\n\nOpen Sleep…',
        _ => '[4] Watch guide — https://support.apple.com/guide\n\nSchedules…',
      };
    container.read(chatMcpConfigProvider.notifier).setEnabled(true);
    await notifier.sendMessage('How do I track sleep?');
    await _pump();

    Future<void> round(String tool, List<Map<String, dynamic>> calls) async {
      for (final args in calls) {
        chatService.controllers.last.add(
          ChatResponse(
            type: ChatResponseType.toolCall,
            toolCall: ToolCallData(tool: tool, arguments: args),
          ),
        );
      }
      await chatService.finish();
      for (var i = 0; i < 6; i++) {
        await _pump();
        if (container.read(chatProvider).pendingToolApproval != null) {
          notifier.approveTool(true);
        }
      }
    }

    await round('web.search', [
      {'q': 'a'},
      {'q': 'b'},
    ]);
    await round('web.fetch', [
      {'url': 'https://support.apple.com/108906'},
      {'url': 'https://support.apple.com/guide'},
    ]);
    expect(mcpTools.executed, hasLength(4));
    chatService.emit('Open the Sleep app and turn on Track Sleep [3].');
    await chatService.finish();
    await _pump();

    final answer = container.read(chatProvider).messages.last.content;
    expect(
      answer,
      'Open the Sleep app and turn on Track Sleep [3].\n\n'
      '**Sources**\n\n'
      '**[1]** [Apple Sleep](https://support.apple.com/108906) · support.apple.com\n\n'
      '**[2]** [Watch guide](https://support.apple.com/guide) · support.apple.com\n\n'
      '**[3]** [Review](https://example.com/sleep) · example.com',
    );
    // Stored with the message, so it survives a reload.
    expect(notifier.saved.last.content, answer);
  });

  test(
    'a long tool result never trims the question from the request',
    () async {
      await notifier.loadConversation(_conversationA);
      mcpTools.enabled = true;
      // About 10k tokens, well over the 4096-token default context.
      mcpTools.result = 'page text ' * 4000;
      container.read(chatMcpConfigProvider.notifier).setEnabled(true);
      await notifier.sendMessage('What does the page say?');
      await _pump();
      chatService.controllers.last.add(
        const ChatResponse(
          type: ChatResponseType.toolCall,
          toolCall: ToolCallData(tool: 'lookup', arguments: {}),
        ),
      );
      await chatService.finish();
      for (var i = 0; i < 5; i++) {
        await _pump();
        if (container.read(chatProvider).pendingToolApproval != null) {
          notifier.approveTool(true);
        }
      }

      final followUp = chatService.requests.last;
      expect(chatService.requests, hasLength(2));
      expect(
        followUp.map((m) => m.content),
        contains('What does the page say?'),
      );
      expect(followUp.where((m) => m.role == MessageRole.tool), hasLength(1));
      // Older history still gives way.
      expect(followUp.map((m) => m.content), isNot(contains('Hi A')));
      await chatService.finish();
      await _pump();
    },
  );

  test('tool follow-ups stop offering tools after the round limit', () async {
    await notifier.loadConversation(_conversationA);
    mcpTools.enabled = true;
    container.read(chatMcpConfigProvider.notifier).setEnabled(true);
    await notifier.sendMessage('Keep looking.');
    await _pump();

    var round = 0;
    while (chatService.offeredTools.last?.isNotEmpty ?? false) {
      chatService.controllers.last.add(
        ChatResponse(
          type: ChatResponseType.toolCall,
          toolCall: ToolCallData(tool: 'lookup', arguments: {'n': round++}),
        ),
      );
      await chatService.finish();
      for (var i = 0; i < 5; i++) {
        await _pump();
        if (container.read(chatProvider).pendingToolApproval != null) {
          notifier.approveTool(true);
        }
      }
      expect(round, lessThan(20));
    }
    expect(round, GenerationSession.maxToolRounds + 1);

    // The last round asks for the final answer, without tools, and the
    // reply says why it stopped.
    expect(
      chatService.requests.last.last.content,
      GenerationSession.finalAnswerInstruction,
    );
    expect(chatService.requests.last.last.role, MessageRole.user);
    chatService.emit('Here is what I found.');
    await chatService.finish();
    await _pump();
    final last = container.read(chatProvider).messages.last;
    expect(last.status, MessageStatus.complete);
    expect(last.content, 'Here is what I found.');
    expect(last.stopReason, toolLimitStopReason);
  });

  test('a final round that still only calls a tool says so', () async {
    await notifier.loadConversation(_conversationA);
    mcpTools.enabled = true;
    container.read(chatMcpConfigProvider.notifier).setEnabled(true);
    await notifier.sendMessage('Keep looking.');
    await _pump();
    var round = 0;
    while (chatService.offeredTools.last?.isNotEmpty ?? false) {
      chatService.controllers.last.add(
        ChatResponse(
          type: ChatResponseType.toolCall,
          toolCall: ToolCallData(tool: 'lookup', arguments: {'n': round++}),
        ),
      );
      await chatService.finish();
      for (var i = 0; i < 5; i++) {
        await _pump();
        if (container.read(chatProvider).pendingToolApproval != null) {
          notifier.approveTool(true);
        }
      }
    }
    chatService.controllers.last.add(
      ChatResponse(
        type: ChatResponseType.toolCall,
        toolCall: ToolCallData(tool: 'lookup', arguments: const {}),
      ),
    );
    await chatService.finish();
    await _pump();
    final last = container.read(chatProvider).messages.last;
    expect(last.status, MessageStatus.error);
    expect(last.errorMessage, contains('no final answer after'));
  });

  test(
    'a round that only thought gets one more round asking for the answer',
    () async {
      await notifier.loadConversation(_conversationA);
      mcpTools.enabled = true;
      container.read(chatMcpConfigProvider.notifier).setEnabled(true);
      await notifier.sendMessage('Tell me about the Mixed Team World Cup.');
      await _pump();
      expect(chatService.offeredTools.last, isNotEmpty);

      // The user's reply: thinking, then the turn ended.
      chatService.emitReasoning(
        'Actually, I have enough... Let me quickly fetch the ITTF article '
        'to add color/authority.',
      );
      await chatService.finish();
      for (var i = 0; i < 4; i++) {
        await _pump();
      }

      expect(chatService.requests, hasLength(2), reason: 'never ends silently');
      expect(chatService.offeredTools.last ?? const [], isEmpty);
      expect(
        chatService.requests.last.last.content,
        GenerationSession.finalAnswerInstruction,
      );
      final thinking = container
          .read(chatProvider)
          .allMessages
          .firstWhere((m) => (m.reasoningContent ?? '').contains('ITTF'));
      expect(thinking.stopReason, needsAnswerStopReason);
      expect(thinking.status, MessageStatus.complete);

      chatService.emit('China won the latest edition [1].');
      await chatService.finish();
      await _pump();
      final last = container.read(chatProvider).messages.last;
      expect(last.content, 'China won the latest edition [1].');
      expect(last.status, MessageStatus.complete);
      expect(last.parentMessageId, thinking.id);
    },
  );

  test('a final-answer round that only thinks again is an error', () async {
    await notifier.loadConversation(_conversationA);
    await notifier.sendMessage('Why is the sky blue?');
    await _pump();
    chatService.emitReasoning('Hmm, Rayleigh scattering.');
    await chatService.finish();
    for (var i = 0; i < 4; i++) {
      await _pump();
    }
    expect(chatService.requests, hasLength(2));
    chatService.emitReasoning('Still thinking.');
    await chatService.finish();
    await _pump();
    expect(chatService.requests, hasLength(2), reason: 'asked once only');
    final last = container.read(chatProvider).messages.last;
    expect(last.status, MessageStatus.error);
    expect(last.errorMessage, contains('only thought'));
  });

  test('a failed tool call still goes back to the model', () async {
    await notifier.loadConversation(_conversationA);
    mcpTools.enabled = true;
    mcpTools.failWith = 'HTTP 403 Forbidden';
    container.read(chatMcpConfigProvider.notifier).setEnabled(true);
    await notifier.sendMessage('Read the ITTF article.');
    await _pump();
    chatService.emitReasoning('Let me fetch the ITTF article.');
    chatService.controllers.last.add(
      ChatResponse(
        type: ChatResponseType.toolCall,
        toolCall: ToolCallData(tool: 'lookup', arguments: const {}),
      ),
    );
    await chatService.finish();
    for (var i = 0; i < 5; i++) {
      await _pump();
      if (container.read(chatProvider).pendingToolApproval != null) {
        notifier.approveTool(true);
      }
    }

    expect(mcpTools.executed, ['lookup']);
    expect(chatService.requests, hasLength(2), reason: 'follow-up sent');
    final toolMessage = chatService.requests.last.lastWhere(
      (m) => m.role == MessageRole.tool,
    );
    expect(toolMessage.content, 'Error: HTTP 403 Forbidden');
    expect(chatService.offeredTools.last, isNotEmpty);
  });

  test('a picture a tool makes shows with its round of the reply', () async {
    await notifier.loadConversation(_conversationA);
    mcpTools.enabled = true;
    mcpTools.result = 'Created picture 2 (128×96) from picture 1.';
    mcpTools.attachments = ['/data/attachments/generated-image-ab12.png'];
    container.read(chatMcpConfigProvider.notifier).setEnabled(true);
    await notifier.sendMessage('Upscale it.');
    await _pump();
    chatService.controllers.last.add(
      ChatResponse(
        type: ChatResponseType.toolCall,
        toolCall: ToolCallData(tool: 'lookup', arguments: const {}),
      ),
    );
    await chatService.finish();
    for (var i = 0; i < 5; i++) {
      await _pump();
      if (container.read(chatProvider).pendingToolApproval != null) {
        notifier.approveTool(true);
      }
    }

    expect(chatService.requests, hasLength(2), reason: 'follow-up sent');
    final round = container
        .read(chatProvider)
        .allMessages
        .firstWhere((m) => m.toolCalls?.isNotEmpty ?? false);
    expect(round.attachmentPaths, [
      '/data/attachments/generated-image-ab12.png',
    ]);
    expect(round.toolEvents!.last.attachments, hasLength(1));
    final toolMessage = chatService.requests.last.lastWhere(
      (m) => m.role == MessageRole.tool,
    );
    expect(toolMessage.content, 'Created picture 2 (128×96) from picture 1.');
  });

  test('the live token count does not depend on how the server splits '
      'its stream', () async {
    final reply = List.filled(
      40,
      '<path d="M10 20 C 30 40, 50 60, 70 80" stroke="#222"/> ',
    ).join();
    List<String> split(List<int> sizes) {
      final parts = <String>[];
      for (var i = 0, k = 0; i < reply.length; k++) {
        final end = (i + sizes[k % sizes.length]).clamp(0, reply.length);
        parts.add(reply.substring(i, end));
        i = end;
      }
      return parts;
    }

    // About 2 characters a token: one token a delta (llama.cpp), about six
    // (TensorFold), and a mix of both.
    final streams = {
      'one token per delta': split([2]),
      'six tokens per delta': split([12]),
      'mixed': split([2, 12, 6, 2, 2, 17]),
    };
    final counts = <String, int>{};
    await notifier.loadConversation(_conversationA);
    for (final MapEntry(:key, :value) in streams.entries) {
      await notifier.sendMessage('Draw it.');
      await _pump();
      for (final part in value) {
        chatService.emit(part);
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
      counts[key] = container.read(chatProvider).liveGeneration!.streamedTokens;
      await chatService.finish();
      await _pump();
    }

    // The same reply over the same 10 s: the same rate within 15 %.
    final rates = counts.map((key, tokens) => MapEntry(key, tokens / 10));
    final reference = rates['one token per delta']!;
    expect(reference, greaterThan(0));
    for (final MapEntry(:key, :value) in rates.entries) {
      expect(value, closeTo(reference, reference * 0.15), reason: key);
    }
  });

  test('a finished reply teaches the server\'s characters per token', () async {
    await notifier.loadConversation(_conversationA);
    await notifier.sendMessage('Draw it.');
    await _pump();
    chatService.emitReasoning('x' * 200);
    chatService.emit('y' * 400);
    chatService.controllers.last.add(
      const ChatResponse(
        type: ChatResponseType.done,
        stats: ChatStats(inputTokens: 12, totalOutputTokens: 300),
      ),
    );
    await chatService.finish();
    await _pump();

    final key = TokenRateCalibration.keyFor('remote', 'model');
    expect(
      container.read(tokenRateCalibrationProvider).charsPerToken(key),
      2.0,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(TokenRateCalibration.prefsKey), contains(key));
  });

  test('a tool call written inside the thinking is run', () async {
    await notifier.loadConversation(_conversationA);
    mcpTools.enabled = true;
    container.read(chatMcpConfigProvider.notifier).setEnabled(true);
    await notifier.sendMessage('Look it up.');
    await _pump();
    chatService.emitReasoning(
      'I should check.\n<tool_call>\n<function=lookup>\n'
      '<parameter=q>\nmixed team\n</parameter>\n</function>\n</tool_call>',
    );
    await chatService.finish();
    for (var i = 0; i < 5; i++) {
      await _pump();
      if (container.read(chatProvider).pendingToolApproval != null) {
        notifier.approveTool(true);
      }
    }

    expect(mcpTools.executed, ['lookup']);
    expect(chatService.requests, hasLength(2));
    final round = container
        .read(chatProvider)
        .allMessages
        .firstWhere((m) => (m.reasoningContent ?? '').contains('I should'));
    expect(round.reasoningContent, isNot(contains('<tool_call>')));
  });

  test(
    'MCP with zero tools keeps normal chat history and flags an empty retry',
    () async {
      await notifier.loadConversation(_conversationA);
      container.read(chatMcpConfigProvider.notifier).setEnabled(true);
      await notifier.sendMessage('Follow-up question.');

      expect(chatService.offeredTools.single, isEmpty);
      expect(
        chatService.requests.single.map((message) => message.content),
        containsAllInOrder(['Hi A', 'Hey', 'Follow-up question.']),
      );
      chatService.emit('An answer');
      await chatService.finish();
      await _pump();

      final reply = container.read(chatProvider).messages.last;
      await notifier.retryMessage(reply.id);
      await chatService.finish();
      await _pump();

      final retry = container.read(chatProvider).messages.last;
      expect(retry.status, MessageStatus.error);
      expect(retry.errorMessage, contains('empty reply'));
    },
  );

  test(
    'retry executes an approved MCP tool and offers the tools again',
    () async {
      mcpTools.enabled = true;
      await notifier.loadConversation(_conversationA);
      container.read(chatMcpConfigProvider.notifier).setEnabled(true);
      await notifier.retryMessage('a-assistant');
      expect(chatService.offeredTools.single?.single.name, 'lookup');

      chatService.emitToolResult('lookup', null);
      await chatService.finish();
      await _pump();
      expect(container.read(chatProvider).pendingToolApproval, isNotNull);
      notifier.approveTool(true);
      await _pump();

      expect(mcpTools.executed, ['lookup']);
      expect(chatService.offeredTools.last?.single.name, 'lookup');
      expect(
        chatService.requests.last
            .singleWhere((message) => message.role == MessageRole.tool)
            .content,
        'Lookup result',
      );
      chatService.emit('Answer based on the lookup.');
      await chatService.finish();
      await _pump();
      expect(
        container.read(chatProvider).messages.last.content,
        'Answer based on the lookup.',
      );
    },
  );

  test('switching chats keeps the reply generating (#94)', () async {
    await startReplyInA();

    await notifier.loadConversation(_conversationB);
    await _pump();

    expect(chatService.cancelCount, 0);
    expect(container.read(chatProvider).isStreaming, isFalse);
    expect(container.read(chatProvider).messages.first.id, 'b-user');
    // The generation for conversation-a should still be tracked.
    final generations = container.read(activeGenerationsProvider);
    expect(generations, contains('conversation-a'));
    // isStreamingProvider is about the *open* chat (B), which is not streaming.
    expect(container.read(isStreamingProvider), isFalse);

    chatService.emit(' world');
    await chatService.finish();
    await _pump();

    final saved = notifier.saved.lastWhere((m) => m.id == 'a-assistant');
    expect(saved.content, contains('world'));
    expect(saved.conversationId, 'conversation-a');
    expect(saved.status, MessageStatus.complete);
    // Chat B's view is untouched by the background completion.
    expect(container.read(chatProvider).messages.first.id, 'b-user');
    expect(container.read(activeGenerationsProvider), isEmpty);
    expect(container.read(isStreamingProvider), isFalse);
  });

  test(
    'returning to the generating chat reattaches to the live reply',
    () async {
      await startReplyInA();
      await notifier.loadConversation(_conversationB);
      await notifier.loadConversation(_conversationA);
      await _pump();

      expect(chatService.cancelCount, 0);
      final state = container.read(chatProvider);
      expect(state.isStreaming, isTrue);
      expect(state.streamingMessage?.id, 'a-assistant');

      chatService.emit(' again');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(
        container.read(chatProvider).streamingMessage?.content,
        contains('again'),
      );

      await chatService.finish();
      await _pump();
      expect(container.read(chatProvider).isStreaming, isFalse);
    },
  );

  test('remote: sending in another chat is allowed (not blocked)', () async {
    await startReplyInA();
    await notifier.loadConversation(_conversationB);

    // With a remote server, sending in chat B should NOT be blocked.
    await notifier.sendMessage('new question');

    // Should not set the on-device busy error.
    expect(
      container.read(chatProvider).errorMessage,
      isNot(onDeviceBusyMessage),
    );
    // Both streams run concurrently.
    expect(chatService.controllers, hasLength(2));
  });

  test('a second switch does not cancel the background reply', () async {
    await startReplyInA();
    await notifier.loadConversation(_conversationB);
    await notifier.startNewConversation();
    await _pump();

    expect(chatService.cancelCount, 0);
    final generations = container.read(activeGenerationsProvider);
    expect(generations, contains('conversation-a'));
  });

  test('cancelGenerationFor stops a background reply', () async {
    await startReplyInA();
    await notifier.loadConversation(_conversationB);

    await notifier.cancelGenerationFor('conversation-a');

    expect(chatService.cancelCount, 1);
    expect(container.read(activeGenerationsProvider), isEmpty);
    expect(container.read(isStreamingProvider), isFalse);
  });

  test('stopping one reply cancels only that service, not the other', () async {
    // Create two controllable services for two concurrent streams.
    final serviceA = _ControllableChatService();
    final serviceB = _ControllableChatService();
    var factoryCallCount = 0;
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        activeServerProvider.overrideWith(_RemoteServerNotifier.new),
        activeChatTargetProvider.overrideWithValue(
          ActiveChatTarget(
            server: _remoteServer,
            selectedModel: null,
            effectiveModelId: 'model',
            modelLabel: 'Model',
          ),
        ),
        chatProvider.overrideWith(_BackgroundTestChatNotifier.new),
        chatServiceProvider.overrideWithValue(serviceA),
        chatServiceFactoryProvider.overrideWithValue((_) {
          factoryCallCount++;
          return factoryCallCount == 1 ? serviceA : serviceB;
        }),
        chatParamsProvider.overrideWithValue(ChatParameters.defaults()),
        chatMcpConfigProvider.overrideWith(_DisabledMcpNotifier.new),
        toolRegistryProvider.overrideWithValue(
          ToolRegistry(providers: const []),
        ),
        chatBackgroundServiceProvider.overrideWithValue(bgService),
        settingsProvider.overrideWith(_TestSettingsNotifier.new),
        voiceModeProvider.overrideWith(_IdleVoiceModeNotifier.new),
        conv.conversationsProvider.overrideWith(_FakeConversationsNotifier.new),
      ],
    );
    await container.read(conv.conversationsProvider.future);
    final n =
        container.read(chatProvider.notifier) as _BackgroundTestChatNotifier;

    // Start reply in A, switch to B, send.
    await n.loadConversation(_conversationA);
    await n.continueFromMessage('a-assistant');
    await _pump();
    serviceA.emit('Hello from A');
    await _pump();

    await n.loadConversation(_conversationB);
    await n.continueFromMessage('b-assistant');
    await _pump();
    serviceB.emit('Hello from B');
    await _pump();

    expect(container.read(activeGenerationsProvider).length, 2);

    // Cancel only B (the open chat).
    expect(container.read(chatProvider).liveGeneration, isNotNull);
    await n.cancelStream();
    await _pump();

    expect(serviceB.cancelCount, 1, reason: 'B should be cancelled');
    expect(serviceA.cancelCount, 0, reason: 'A should still run');
    expect(container.read(chatProvider).liveGeneration, isNull);
    expect(container.read(activeGenerationsProvider).length, 1);
    expect(
      container.read(activeGenerationsProvider),
      contains('conversation-a'),
    );
  });

  ProviderContainer buildContainer({
    required Server server,
    required ChatService Function(Server) factory,
  }) {
    final c = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          container.read(sharedPreferencesProvider),
        ),
        activeServerProvider.overrideWith(_RemoteServerNotifier.new),
        activeChatTargetProvider.overrideWithValue(
          ActiveChatTarget(
            server: server,
            selectedModel: null,
            effectiveModelId: 'model',
            modelLabel: 'Model',
          ),
        ),
        chatProvider.overrideWith(_BackgroundTestChatNotifier.new),
        chatServiceProvider.overrideWithValue(chatService),
        chatServiceFactoryProvider.overrideWithValue(factory),
        chatParamsProvider.overrideWithValue(ChatParameters.defaults()),
        chatMcpConfigProvider.overrideWith(_DisabledMcpNotifier.new),
        toolRegistryProvider.overrideWithValue(
          ToolRegistry(providers: const []),
        ),
        chatBackgroundServiceProvider.overrideWithValue(bgService),
        settingsProvider.overrideWith(_TestSettingsNotifier.new),
        voiceModeProvider.overrideWith(_IdleVoiceModeNotifier.new),
        conv.conversationsProvider.overrideWith(_FakeConversationsNotifier.new),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('concurrent remote replies stream into their own chats', () async {
    final serviceA = _ControllableChatService();
    final serviceB = _ControllableChatService();
    var built = 0;
    final c = buildContainer(
      server: _remoteServer,
      factory: (_) => ++built == 1 ? serviceA : serviceB,
    );
    await c.read(conv.conversationsProvider.future);
    final n = c.read(chatProvider.notifier) as _BackgroundTestChatNotifier;

    await n.loadConversation(_conversationA);
    await n.continueFromMessage('a-assistant');
    await _pump();
    serviceA.emit(' one');

    await n.loadConversation(_conversationB);
    await n.continueFromMessage('b-assistant');
    await _pump();
    serviceB.emit(' two');
    await _pump();

    expect(c.read(activeGenerationsProvider).keys, [
      'conversation-a',
      'conversation-b',
    ]);
    expect(bgService.startCount, 1);

    // A finishes while B is the open chat; B keeps streaming.
    await serviceA.finish();
    await _pump();
    expect(c.read(activeGenerationsProvider).keys, ['conversation-b']);
    expect(c.read(chatProvider).isStreaming, isTrue);
    expect(bgService.stopCount, 0);

    await serviceB.finish();
    await _pump();

    final a = n.saved.lastWhere((m) => m.id == 'a-assistant');
    final b = n.saved.lastWhere((m) => m.id == 'b-assistant');
    expect(a.conversationId, 'conversation-a');
    expect(a.content, contains('one'));
    expect(a.content, isNot(contains('two')));
    expect(b.conversationId, 'conversation-b');
    expect(b.content, contains('two'));
    expect(b.content, isNot(contains('one')));
    expect(c.read(activeGenerationsProvider), isEmpty);
    expect(bgService.stopCount, 1);
  });

  test('on-device: a second chat cannot send while one is replying', () async {
    final onDeviceService = _ControllableChatService();
    final c = buildContainer(
      server: _onDeviceServer,
      factory: (_) => onDeviceService,
    );
    await c.read(conv.conversationsProvider.future);
    final n = c.read(chatProvider.notifier) as _BackgroundTestChatNotifier;

    await n.loadConversation(_conversationA);
    await n.continueFromMessage('a-assistant');
    await _pump();
    onDeviceService.emit(' hi');
    await n.loadConversation(_conversationB);
    await _pump();

    await n.sendMessage('blocked question');

    expect(c.read(chatProvider).errorMessage, onDeviceBusyMessage);
    expect(onDeviceService.controllers, hasLength(1));
    expect(
      c.read(activeGenerationsProvider).keys,
      ['conversation-a'],
      reason: 'the on-device reply in A keeps running',
    );
    expect(onDeviceService.cancelCount, 0);

    // Once it finishes, the other chat may send.
    await onDeviceService.finish();
    await _pump();
    await n.sendMessage('now allowed');
    expect(c.read(chatProvider).errorMessage, isNot(onDeviceBusyMessage));
    expect(onDeviceService.controllers, hasLength(2));
  });

  test('cancelAllGenerations clears every session', () async {
    await startReplyInA();

    await notifier.cancelAllGenerations();

    expect(chatService.cancelCount, 1);
    expect(container.read(activeGenerationsProvider), isEmpty);
  });

  test(
    'background service starts once and stops after the last session ends',
    () async {
      await startReplyInA();
      expect(bgService.startCount, 1);
      expect(bgService.stopCount, 0);

      await chatService.finish();
      await _pump();

      expect(bgService.startCount, 1);
      expect(bgService.stopCount, 1);
    },
  );
}

Future<void> _pump() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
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

final _onDeviceServer = Server(
  id: 'on-device',
  name: 'On-device',
  type: ServerType.onDevice,
  host: 'localhost',
  port: 0,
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

Message _message(
  String id,
  String conversationId,
  MessageRole role,
  String content, {
  String? parentId,
  int threadOrder = 0,
}) => Message(
  id: id,
  conversationId: conversationId,
  role: role,
  content: content,
  createdAt: DateTime.utc(2026, 9, 28),
  variantGroupId: id,
  threadOrder: threadOrder,
  isActiveVariant: true,
  parentMessageId: parentId,
);

final _messagesByConversation = {
  'conversation-a': [
    _message('a-user', 'conversation-a', MessageRole.user, 'Hi A'),
    _message(
      'a-assistant',
      'conversation-a',
      MessageRole.assistant,
      'Hey',
      parentId: 'a-user',
      threadOrder: 1,
    ),
  ],
  'conversation-b': [
    _message('b-user', 'conversation-b', MessageRole.user, 'Hi B'),
    _message(
      'b-assistant',
      'conversation-b',
      MessageRole.assistant,
      'Yo',
      parentId: 'b-user',
      threadOrder: 1,
    ),
  ],
};

class _BackgroundTestChatNotifier extends ChatNotifier {
  final List<Message> saved = [];

  @override
  ChatState build() => const ChatState();

  @override
  Future<List<Message>> loadConversationMessages(String conversationId) async {
    final base = _messagesByConversation[conversationId] ?? const [];
    // Later saves replace the seeded copy, like the database would.
    return base.map((message) {
      return saved.lastWhere((s) => s.id == message.id, orElse: () => message);
    }).toList();
  }

  @override
  Future<void> persistMessage(Message message) async {
    saved.add(message);
  }
}

class _ControllableChatService implements ChatService {
  final List<StreamController<ChatResponse>> controllers = [];
  final List<List<Message>> requests = [];
  final List<List<ToolDefinition>?> offeredTools = [];
  int cancelCount = 0;

  void emit(String content) {
    controllers.last.add(
      ChatResponse(type: ChatResponseType.message, content: content),
    );
  }

  void emitReasoning(String text) {
    controllers.last.add(
      ChatResponse(type: ChatResponseType.reasoning, reasoningContent: text),
    );
  }

  void emitToolResult(String name, String? output) {
    controllers.last.add(
      ChatResponse(
        type: ChatResponseType.toolCall,
        toolCall: ToolCallData(tool: name, arguments: const {}, output: output),
      ),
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
    requests.add(messages);
    offeredTools.add(tools);
    return controller.stream;
  }

  @override
  void cancelStream() {
    cancelCount++;
  }
}

class _TestMcpToolProvider implements ToolProvider {
  bool enabled = false;
  String result = 'Lookup result';
  List<String> names = ['lookup'];
  String Function(String name, Map<String, dynamic> args)? respond;

  /// When set, every call fails with this error.
  String? failWith;

  /// Files a successful call reports it made (pictures).
  List<String> attachments = const [];
  final executed = <String>[];

  @override
  Future<List<ToolDefinition>> listTools() async => [
    if (enabled)
      for (final name in names)
        ToolDefinition(
          name: name,
          description: 'Look up a value.',
          inputSchema: const {'type': 'object'},
          providerType: ToolProviderType.mcp,
        ),
  ];

  @override
  Future<ToolExecutionResult> execute(
    String name,
    Map<String, dynamic> args,
  ) async {
    executed.add(name);
    if (failWith case final error?) return ToolExecutionResult.failure(error);
    return ToolExecutionResult.success(
      respond?.call(name, args) ?? result,
      attachments: attachments,
    );
  }
}

class _FakeConversationsNotifier extends conv.ConversationsNotifier {
  final countedPrompts = <String>[];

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
  Future<void> incrementPromptsProcessed(String id) async {
    countedPrompts.add(id);
  }
}

class _RemoteServerNotifier extends ActiveServerNotifier {
  @override
  Server? build() => _remoteServer;
}

class _DisabledMcpNotifier extends ChatMcpConfigNotifier {
  @override
  ChatMcpConfig build() => const ChatMcpConfig(enabled: false);
}

class _TestChatBackgroundService extends ChatBackgroundService {
  int startCount = 0;
  int stopCount = 0;

  @override
  Future<void> start() async {
    startCount++;
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }
}

class _TestSettingsNotifier extends SettingsNotifier {
  @override
  AppSettings build() => AppSettings(
    mcpEnabled: false,
    newChatMcpEnabled: false,
    resumeLastChat: false,
    autoGenerateTitle: false,
  );
}

class _IdleVoiceModeNotifier extends VoiceModeNotifier {
  @override
  VoiceModeState build() => const VoiceModeState();
}
