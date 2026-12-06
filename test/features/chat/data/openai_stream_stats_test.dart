import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/features/chat/data/chat_service.dart';
import 'package:localmind/features/chat/data/models/chat_parameters.dart';
import 'package:localmind/features/chat/data/models/message.dart';
import 'package:localmind/features/chat/providers/generation_session.dart';
import 'package:localmind/features/chat/data/token_rate_calibration.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:localmind/features/servers/data/models/server.dart';

/// Answers each request with [lines] as an SSE stream; the first
/// [rejectFirst] requests get HTTP 400 instead.
class _Sse extends Interceptor {
  _Sse(this.lines, {this.rejectFirst = 0});

  final List<String> lines;
  int rejectFirst;
  final bodies = <Map<String, dynamic>>[];

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    bodies.add(jsonDecode(jsonEncode(options.data)) as Map<String, dynamic>);
    if (rejectFirst > 0) {
      rejectFirst--;
      handler.reject(
        DioException(
          requestOptions: options,
          type: DioExceptionType.badResponse,
          response: Response(requestOptions: options, statusCode: 400),
        ),
      );
      return;
    }
    final controller = StreamController<Uint8List>();
    handler.resolve(
      Response(
        requestOptions: options,
        statusCode: 200,
        data: ResponseBody(controller.stream, 200),
      ),
    );
    Future.microtask(() async {
      for (final line in lines) {
        controller.add(Uint8List.fromList(utf8.encode('$line\n')));
      }
      await controller.close();
    });
  }
}

final _server = Server(
  id: 'aigate',
  name: 'AIGate',
  type: ServerType.openAICompatible,
  host: 'localhost',
  port: 8787,
  createdAt: DateTime.utc(2026, 12, 5),
  lastConnectedAt: DateTime.utc(2026, 12, 5),
);

Future<List<ChatResponse>> _send(_Sse sse) =>
    OpenAICompatibleChatService(Dio()..interceptors.add(sse))
        .sendMessage(
          server: _server,
          modelId: 'qwen4-35b-a3b',
          messages: [
            Message(
              id: 'u',
              conversationId: 'c',
              role: MessageRole.user,
              content: 'SVG of a panda riding a bike',
              createdAt: DateTime.utc(2026, 12, 5),
            ),
          ],
          params: ChatParameters.defaults(),
        )
        .toList();

String _data(Object json) => 'data: ${jsonEncode(json)}';

/// The tail of a llama-server stream (MTP on) relayed by AIGate: the last
/// delta, the finish chunk, then the usage chunk with llama.cpp's timings.
final _llamaTail = [
  _data({
    'choices': [
      {
        'index': 0,
        'delta': {'reasoning_content': 'Let me draw the wheels.'},
      },
    ],
  }),
  _data({
    'choices': [
      {
        'index': 0,
        'delta': {'content': '<svg/>'},
      },
    ],
  }),
  _data({
    'choices': [
      {'index': 0, 'delta': {}, 'finish_reason': 'stop'},
    ],
  }),
  // Captured verbatim from llama-server (Qwen4 35B A3B, MTP on) through
  // AIGate on 2026-12-05.
  'data: {"choices": [], "usage": {"completion_tokens": 800, '
      '"prompt_tokens": 38, "total_tokens": 838, "prompt_tokens_details": '
      '{"cached_tokens": 0}}, "timings": {"cache_n": 0, "prompt_n": 38, '
      '"prompt_ms": 282.758, "prompt_per_token_ms": 7.441, '
      '"prompt_per_second": 134.390538906061, "predicted_n": 800, '
      '"predicted_ms": 8936.428, "predicted_per_token_ms": 11.184515644555695, '
      '"predicted_per_second": 89.40932551574298, "draft_n": 632, '
      '"draft_n_accepted": 482}}',
  'data: [DONE]',
];

void main() {
  group('OpenAI-compatible stream stats', () {
    test('asks for usage and reports the server\'s counts and speed', () async {
      final sse = _Sse(_llamaTail);
      final responses = await _send(sse);

      expect(sse.bodies.single['stream_options'], {'include_usage': true});
      final stats = responses
          .singleWhere((r) => r.type == ChatResponseType.done)
          .stats!;
      expect(stats.totalOutputTokens, 800);
      expect(stats.inputTokens, 38);
      expect(stats.tokensPerSecond, closeTo(89.4, 0.01));
    });

    test('usage alone gives counts but leaves the speed to the app', () {
      final stats = openAIStreamStats({
        'choices': [],
        'usage': {
          'prompt_tokens': 12,
          'completion_tokens': 340,
          'completion_tokens_details': {'reasoning_tokens': 200},
        },
      }, null)!;
      expect(stats.totalOutputTokens, 340);
      expect(stats.reasoningOutputTokens, 200);
      expect(stats.tokensPerSecond, isNull);
      expect(openAIStreamStats({'choices': []}, stats), same(stats));
      expect(openAIStreamStats({'choices': []}, null), isNull);
    });

    test(
      'a server that rejects stream_options is asked again without it',
      () async {
        final sse = _Sse(_llamaTail, rejectFirst: 1);
        final responses = await _send(sse);

        expect(sse.bodies, hasLength(2));
        expect(sse.bodies.last.containsKey('stream_options'), isFalse);
        expect(responses.any((r) => r.type == ChatResponseType.error), isFalse);
        expect(
          responses.where((r) => r.type == ChatResponseType.message),
          isNotEmpty,
        );
      },
    );
  });

  test('speed from token counts is measured from the first token', () {
    final session = GenerationSession(
      conversationId: 'c',
      server: _server,
      chatService: OpenAICompatibleChatService(Dio()),
      persisted: false,
    );
    final start = DateTime(2026, 12, 5, 14, 48);
    session
      ..startTime = start
      // 9117 prompt tokens took 2.3 s before the first token.
      ..firstTokenTime = start.add(const Duration(milliseconds: 2300));
    final end = start.add(const Duration(milliseconds: 2300 + 54766));
    expect(session.tokensPerSecondFor(4321, end), closeTo(78.9, 0.1));
    expect(session.tokensPerSecondFor(null, end), isNull);
  });

  group('TokenRateCalibration', () {
    test('counts text, learnt from usage, per server and model', () {
      final rates = TokenRateCalibration();
      const tf = 'aigate|qwen3.8-flash-next-iq4_xs';
      // Before any usage: 2.4 characters a token.
      expect(rates.estimate(tf, 3072), 1280);
      // The captured TensorFold run: 1500 tokens in 3072 characters
      // (284 deltas, 5.3 tokens each).
      rates.record(tf, tokens: 1500, chars: 3072);
      expect(rates.estimate(tf, 3072), 1500);
      // A new model on the same server starts from the server's value;
      // other servers keep the default.
      expect(
        rates.charsPerToken('aigate|qwen4-35b-a3b'),
        closeTo(2.048, 0.001),
      );
      expect(rates.charsPerToken('ollama|qwen4-35b-a3b'), 2.4);
      // Newer replies move it half way.
      rates.record(tf, tokens: 1000, chars: 4000);
      expect(rates.charsPerToken(tf), closeTo((2.048 + 4) / 2, 0.001));
      rates.record(tf, tokens: 0, chars: 10);
      expect(rates.charsPerToken(tf), closeTo(3.024, 0.001));
      rates.record('aigate|qwen4-35b-a3b', tokens: 1000, chars: 2100);
      expect(
        rates.charsPerToken('aigate|new-model'),
        closeTo((3.024 + 2.1) / 2, 0.001),
      );
    });

    test('a first TensorFold reply reads within 15 % of the server', () {
      // The S26U reply of 2026-12-05 16:02: 9773 tokens decoded in 139.7 s
      // (70.0 tok/s) over 2343 rounds, about 4.2 tokens a delta. Its text
      // ran 2.05 characters a token (as measured on AXN with thinking off).
      final rates = TokenRateCalibration();
      const key = 'aigate|qwen3.8-flash-next-iq4_xs';
      const tokens = 9773, seconds = 139.7;
      final chars = (tokens * 2.05).round();
      var streamed = 0;
      final perDelta = [8, 9, 8, 9, 9]; // ~4.2 tokens x 2.05 characters
      for (var k = 0; streamed < chars; k++) {
        streamed = (streamed + perDelta[k % perDelta.length]).clamp(0, chars);
      }
      final live = rates.estimate(key, streamed) / seconds;
      expect(live, closeTo(70.0, 70.0 * 0.15));
    });

    test('rates survive a restart', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      TokenRateCalibration(prefs).record('s|m', tokens: 100, chars: 250);
      expect(TokenRateCalibration(prefs).charsPerToken('s|m'), 2.5);
      await prefs.setString(TokenRateCalibration.prefsKey, 'not json');
      expect(TokenRateCalibration(prefs).charsPerToken('s|m'), 2.4);
    });
  });
}
