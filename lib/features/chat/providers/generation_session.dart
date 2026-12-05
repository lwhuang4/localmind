import 'dart:async';

import 'package:dio/dio.dart';

import 'package:localmind/features/servers/data/models/server.dart';

import '../data/chat_service.dart';
import '../data/models/message.dart' show Message;

/// Snapshot of a reply that is generating, exposed to the UI. Only the
/// conversation and whether it occupies the (single) on-device engine matter
/// to views.
class ActiveGeneration {
  const ActiveGeneration({
    required this.conversationId,
    required this.isOnDevice,
  });

  final String conversationId;
  final bool isOnDevice;
}

/// Everything that belongs to one in-flight reply. Remote replies (LM Studio,
/// Ollama, OpenRouter, ...) can run one session per conversation at the same
/// time; on-device replies share a single engine, so at most one on-device
/// session exists at a time.
class GenerationSession {
  GenerationSession({
    required this.conversationId,
    required this.server,
    required this.chatService,
    required this.persisted,
    this.imageCancelToken,
    this.countsAsPrompt = false,
    this.turnInstruction,
  });

  static const _checkpointChunkThreshold = 20;
  static const _checkpointTimeThreshold = Duration(seconds: 2);

  final String conversationId;
  final Server server;

  /// Service that owns this stream. Cancelling must target it, never a
  /// service shared with another reply.
  final ChatService chatService;

  /// False for temporary chats, whose messages are never written to disk.
  final bool persisted;
  final CancelToken? imageCancelToken;
  bool get isImageGeneration => imageCancelToken != null;

  /// Whether this reply is a user prompt that should increment the per-chat
  /// prompts-processed counter once it completes successfully.
  final bool countsAsPrompt;

  /// One-reply instruction from the composer. Kept for the whole turn so
  /// tool follow-up requests carry it too.
  final String? turnInstruction;

  /// Web search results gathered for this turn, when the user asked for a
  /// search on this message. Kept for tool follow-ups like
  /// [turnInstruction].
  String? webContext;

  /// Tool follow-up requests already sent in this turn. Follow-ups offer
  /// the tools again until [maxToolRounds], so a model can search and then
  /// read a page.
  int toolRounds = 0;
  static const maxToolRounds = 5;

  /// This round must write the final answer: no tools are offered and the
  /// request ends with [finalAnswerInstruction]. Set once per turn, when a
  /// round only thought or the tool rounds ran out.
  bool finalAnswer = false;

  /// Sent (API only, never saved or shown) as the last message of a
  /// [finalAnswer] round.
  static const finalAnswerInstruction =
      'Write your final answer to my request now, using what you have '
      'already found (cite the sources you used as [n]). Do not call any '
      'more tools.';

  bool get isOnDevice => server.isOnDevice;

  StreamSubscription<ChatResponse>? subscription;
  Timer? uiUpdateTimer;

  /// Most recent snapshot of the streaming assistant message. A chat that is
  /// reopened while this reply still runs reattaches to it.
  Message? latestMessage;

  /// Set once the reply is cancelled or replaced; late events are ignored.
  bool cancelled = false;

  /// The chat's pictures as numbered for the image tools this round.
  List<String> chatImages = const [];

  /// Stops work a tool started for this reply (a picture job).
  void Function()? onDetach;

  /// Set once the prompt has been counted, so it is never counted twice.
  bool promptCounted = false;

  int chunkCount = 0;
  DateTime? lastCheckpointTime;
  int lastSavedContentLength = 0;
  int lastSavedReasoningLength = 0;

  ChatStats? stats;
  DateTime? startTime;
  DateTime? firstTokenTime;

  /// Text deltas (answer and thinking) received so far: about one token
  /// each on llama.cpp, Ollama and most OpenAI-compatible servers.
  int streamedDeltas = 0;

  void resetStreamMetrics() {
    stats = null;
    startTime = DateTime.now();
    firstTokenTime = null;
    streamedDeltas = 0;
  }

  /// Decode speed when the server reports token counts but no speed: from
  /// the first token, so prompt processing doesn't halve it.
  double? tokensPerSecondFor(int? tokens, DateTime end) {
    final from = firstTokenTime ?? startTime;
    if (tokens == null || tokens <= 0 || from == null) return null;
    final ms = end.difference(from).inMilliseconds;
    return ms > 0 ? tokens / (ms / 1000) : null;
  }

  /// Records the first token of the reply. Returns true only on the first
  /// call, so callers can run one-time transitions without re-checking.
  bool noteFirstToken() {
    if (firstTokenTime != null) return false;
    firstTokenTime = DateTime.now();
    return true;
  }

  bool shouldCheckpointSave(Message message) {
    final now = DateTime.now();
    final contentLength = message.content.length;
    final reasoningLength = message.reasoningContent?.length ?? 0;

    final hasNewContent =
        contentLength > lastSavedContentLength ||
        reasoningLength > lastSavedReasoningLength;
    if (!hasNewContent) return false;

    final meetsChunkThreshold = chunkCount >= _checkpointChunkThreshold;
    final meetsTimeThreshold =
        lastCheckpointTime != null &&
        now.difference(lastCheckpointTime!) >= _checkpointTimeThreshold;

    return meetsChunkThreshold || meetsTimeThreshold;
  }

  void resetCheckpointMetrics() {
    chunkCount = 0;
    lastCheckpointTime = DateTime.now();
  }

  void updateSavedMetrics(Message message) {
    lastSavedContentLength = message.content.length;
    lastSavedReasoningLength = message.reasoningContent?.length ?? 0;
  }

  void cancelUiTimer() {
    uiUpdateTimer?.cancel();
    uiUpdateTimer = null;
  }

  /// Stops delivering events for this reply and cancels the UI timer and the
  /// stream subscription. Does not cancel the underlying request.
  Future<void> detach() async {
    cancelled = true;
    imageCancelToken?.cancel();
    onDetach?.call();
    cancelUiTimer();
    final sub = subscription;
    subscription = null;
    if (sub != null) {
      await sub.cancel();
    }
  }
}
