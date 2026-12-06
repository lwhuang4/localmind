import 'dart:async';
import 'package:flutter/material.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/theme/colors.dart';
import 'package:localmind/features/chat/data/models/message.dart';
import 'package:localmind/features/chat/views/components/processing_indicator.dart';
import 'package:localmind/features/chat/views/components/typing_indicator.dart';
import 'package:localmind/features/chat/views/components/reasoning_widget.dart';
import 'package:localmind/features/chat/views/components/message_action_bar.dart';
import 'package:localmind/features/chat/views/components/message_actions_sheet.dart';
import 'package:localmind/features/chat/views/components/tts_reading_markdown.dart';
import 'package:localmind/features/chat/views/components/message_variant_navigator.dart';
import 'package:localmind/features/chat/providers/generation_session.dart';
import 'package:localmind/features/chat/utils/tool_turns.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/chat/data/tools/web/web_sources.dart';
import 'markdown/web_image.dart';
import 'tool_bubble/tool_activity_line.dart';
import 'tool_bubble/tool_timeline.dart';
import 'tool_bubble/image_tool_progress.dart';
import 'chat_error_display.dart';
import 'attachment_list.dart';
import '../../../data/image_generation_service.dart';

class AssistantBubble extends StatelessWidget {
  const AssistantBubble({
    super.key,
    required this.message,
    this.onCopy,
    this.onRetry,
    this.onDelete,
    this.onEdit,
    this.onBranch,
    this.onContinue,
    this.onModelTap,
    this.onModelLongPress,
    this.onCycleVariant,
    this.onSave,
    this.onShare,
    this.allMessages = const [],
    this.isStreaming = false,
    this.toolActivity = ToolActivityMode.full,
    this.toolTurn = const ToolTurnSlot(),
    this.answerKey,
  });

  final Message message;
  final List<Message> allMessages;
  final VoidCallback? onCopy;
  final VoidCallback? onRetry;
  final VoidCallback? onDelete;
  final VoidCallback? onEdit;
  final VoidCallback? onBranch;
  final VoidCallback? onContinue;
  final void Function(Message message)? onSave;
  final VoidCallback? onShare;
  final VoidCallback? onModelTap;
  final VoidCallback? onModelLongPress;
  final void Function(int direction)? onCycleVariant;
  final bool isStreaming;

  /// How tool calls show (the Tool activity setting).
  final ToolActivityMode toolActivity;

  /// Where this message sits in a reply that used tools.
  final ToolTurnSlot toolTurn;

  /// Wraps the answer text while it streams (see ChatAutoScrollController).
  final GlobalKey? answerKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final attachments = message.attachmentPaths ?? const <String>[];
    final imageOnly = message.content.trim().isEmpty && attachments.isNotEmpty;
    final imageError =
        ImageGenerationFailure.fromCode(message.errorMessage) != null;
    final muted = isDark ? AppColors.darkMutedText : AppColors.lightMutedText;

    final webImages = webImagesFromEvents(
      toolTurn.chainToolEvents ?? message.toolEvents,
    );
    // Pictures the tools found but the final answer doesn't show itself.
    final unshownImages = toolTurn.showActionBar && !isStreaming
        ? {
            for (final image in webImages.values)
              if (!message.content.contains('![')) image.imageUrl: image,
          }.values.take(6).toList()
        : const <WebSource>[];

    return WebImageScope(
      images: webImages,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.reasoningContent != null &&
                message.reasoningContent!.isNotEmpty)
              ReasoningWidget(
                reasoningContent: message.reasoningContent,
                isStreaming: isStreaming,
              ),
            if (isStreaming && message.content.isEmpty && message.isProcessing)
              const ProcessingIndicator()
            else if (isStreaming && message.content.isEmpty)
              const TypingIndicator()
            else if (isStreaming)
              KeyedSubtree(
                key: answerKey,
                child: _StreamingContent(
                  messageId: message.id,
                  content: message.content,
                  isDark: isDark,
                ),
              )
            else if (message.content.isEmpty &&
                !imageOnly &&
                !imageError &&
                (message.reasoningContent?.isEmpty ?? true) &&
                (message.toolEvents?.isEmpty ?? true))
              Text(
                AppLocalizations.of(context)!.no_response,
                style: TextStyle(
                  fontSize: 14,
                  fontStyle: FontStyle.italic,
                  color: muted,
                ),
              )
            else if (message.content.trim().isNotEmpty)
              TtsReadingMarkdown(
                messageId: message.id,
                content: message.content,
                isDark: isDark,
              ),
            if (isStreaming) const ImageToolProgress(),
            if (message.stopReason == toolLimitStopReason && !isStreaming)
              Padding(
                key: const ValueKey('tool_limit_note'),
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Stopped after ${GenerationSession.maxToolRounds + 1} '
                  'tool rounds',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ),
            if (unshownImages.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: WebImageGrid(images: unshownImages),
              ),
            if (attachments.isNotEmpty)
              AttachmentList(paths: attachments, isUser: false),
            if (message.status == MessageStatus.error &&
                message.errorMessage != null &&
                message.errorMessage!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.red.withValues(alpha: 0.2),
                    ),
                  ),
                  child: ChatErrorDisplay(errorMessage: message.errorMessage!),
                ),
              ),
            if (toolActivity == ToolActivityMode.full &&
                (message.toolEvents?.isNotEmpty ?? false))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ToolTimeline(events: message.toolEvents!),
              )
            else if (toolActivity != ToolActivityMode.full &&
                !toolTurn.hideOwnToolEvents &&
                ((toolTurn.turnToolEvents ?? message.toolEvents)?.isNotEmpty ??
                    false))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: ToolActivityLine(
                  events: toolTurn.turnToolEvents ?? message.toolEvents!,
                  errorsOnly: toolActivity == ToolActivityMode.hidden,
                ),
              ),
            if (isStreaming && message.content.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: _StreamingIndicator(),
              ),
            // The model name, time and generation stats live in the
            // actions sheet ("more") rather than under every reply.
            if (!isStreaming && toolTurn.showActionBar)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Transform.translate(
                      offset: const Offset(-10, 0),
                      child: MessageActionBar(
                        actions: MessageActions(
                          content: imageOnly || imageError
                              ? ''
                              : message.content.isEmpty
                              ? AppLocalizations.of(context)!.no_response
                              : message.content,
                          messageId: message.id,
                          conversationId: message.conversationId,
                          modelId: message.modelId,
                          createdAt: message.createdAt,
                          tokenCount: message.tokenCount,
                          inputTokenCount: message.inputTokenCount,
                          generationTimeMs: message.generationTimeMs,
                          ttftMs: message.ttftMs,
                          tokensPerSecond: message.tokensPerSecond,
                          stopReason: message.stopReason,
                          onCopy: onCopy,
                          onRetry: onRetry,
                          onDelete: onDelete,
                          onEdit: imageOnly || imageError ? null : onEdit,
                          onBranch: onBranch,
                          onContinue: imageOnly || imageError
                              ? null
                              : onContinue,
                          onSave: imageOnly || imageError || onSave == null
                              ? null
                              : () => onSave!(message),
                          onShare: imageError ? null : onShare,
                          onModelInfo: imageOnly || imageError
                              ? null
                              : onModelLongPress,
                        ),
                      ),
                    ),
                    const Spacer(),
                    if (onCycleVariant != null)
                      MessageVariantNavigator(
                        message: message,
                        allMessages: allMessages,
                        onCycle: onCycleVariant!,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StreamingContent extends StatefulWidget {
  const _StreamingContent({
    required this.messageId,
    required this.content,
    required this.isDark,
  });

  final String messageId;
  final String content;
  final bool isDark;

  @override
  State<_StreamingContent> createState() => _StreamingContentState();
}

class _StreamingContentState extends State<_StreamingContent> {
  static const Duration _updateInterval = Duration(milliseconds: 80);
  Timer? _flushTimer;
  String _visibleContent = '';

  @override
  void initState() {
    super.initState();
    _visibleContent = widget.content;
  }

  @override
  void didUpdateWidget(covariant _StreamingContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content == widget.content) {
      return;
    }

    if (widget.content.length < _visibleContent.length) {
      _flushTimer?.cancel();
      _visibleContent = widget.content;
      return;
    }

    _flushTimer ??= Timer(_updateInterval, () {
      _flushTimer = null;
      if (mounted) {
        setState(() {
          _visibleContent = widget.content;
        });
      }
    });
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TtsReadingMarkdown(
      messageId: widget.messageId,
      content: _visibleContent,
      isDark: widget.isDark,
      streaming: true,
    );
  }
}

class _StreamingIndicator extends StatefulWidget {
  const _StreamingIndicator();

  @override
  State<_StreamingIndicator> createState() => _StreamingIndicatorState();
}

class _StreamingIndicatorState extends State<_StreamingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<Animation<double>> _animations;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1100),
      vsync: this,
    )..repeat();

    _animations = List.generate(3, (index) {
      return Tween<double>(begin: 0, end: 1).animate(
        CurvedAnimation(
          parent: _controller,
          curve: Interval(
            index * 0.2,
            0.6 + index * 0.2,
            curve: Curves.easeInOut,
          ),
        ),
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dotColor = isDark
        ? AppColors.darkMutedText
        : AppColors.lightMutedText;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(3, (index) {
        return AnimatedBuilder(
          animation: _animations[index],
          builder: (context, child) {
            return Container(
              margin: EdgeInsets.only(right: index == 2 ? 0 : 4),
              child: Transform.translate(
                offset: Offset(0, -2.5 * _animations[index].value),
                child: Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: dotColor.withValues(
                      alpha: 0.35 + 0.65 * _animations[index].value,
                    ),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            );
          },
        );
      }),
    );
  }
}
