import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:localmind/l10n/app_localizations.dart';

import '../../../tts/providers/reading_follow_provider.dart';
import '../../../tts/providers/tts_providers.dart';
import '../../../tts/utils/tts_reading.dart';
import 'chat_bubble/markdown/themed_gpt_markdown.dart';

/// Renders an assistant reply, and while that reply is read aloud it
/// highlights the sentence being spoken and keeps it in view (t87 E,
/// PerfTrack Speak's follow). Scrolling away by hand shows the
/// 'Follow reading' chip (see [ReadAloudFollowButton]); the highlight is
/// gone when the reading stops.
class TtsReadingMarkdown extends ConsumerStatefulWidget {
  const TtsReadingMarkdown({
    super.key,
    required this.messageId,
    required this.content,
    required this.isDark,
    this.streaming = false,
  });

  final String messageId;
  final String content;
  final bool isDark;

  /// The reply is still arriving (t90): not selectable, and it only
  /// scrolls to the sentence when it is off screen, so the chat's own
  /// streaming scroll isn't fought.
  final bool streaming;

  @override
  ConsumerState<TtsReadingMarkdown> createState() => _TtsReadingMarkdownState();
}

class _TtsReadingMarkdownState extends ConsumerState<TtsReadingMarkdown> {
  final GlobalKey _markKey = GlobalKey();
  TtsReadingMap? _map;
  String? _mapSpoken;
  String? _mapContent;
  int? _followedIndex;
  bool _wasUserPaused = false;

  @override
  Widget build(BuildContext context) {
    // (processed text, offset) while this message is the one being read.
    final reading = ref.watch(
      ttsProvider.select(
        (s) =>
            s.isSpeaking &&
                !s.isPreview &&
                s.playingMessageId == widget.messageId &&
                s.playingContent != null
            ? (s.playingContent!, _spokenOffset(s))
            : null,
      ),
    );
    final follow = ref.watch(readingFollowProvider);

    if (reading == null) {
      _map = null;
      _mapSpoken = null;
      _mapContent = null;
      if (_followedIndex != null) _followedIndex = null;
      if (follow.userPaused) {
        // Let the next reading follow again.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) ref.read(readingFollowProvider.notifier).reset();
        });
      }
      _wasUserPaused = follow.userPaused;
      return _markdown(widget.content);
    }

    final spoken = reading.$1;
    if (_map == null || _mapSpoken != spoken || _mapContent != widget.content) {
      _mapSpoken = spoken;
      _mapContent = widget.content;
      _map = TtsReadingMap.build(content: widget.content, spoken: spoken);
    }
    final part = _map!.partForSpokenOffset(spoken, reading.$2);
    final decorated = part == null ? null : _map!.decoratedContent(part);

    final resumed = _wasUserPaused && !follow.userPaused;
    _wasUserPaused = follow.userPaused;
    final index = part == null ? null : _map!.parts.indexOf(part);
    if (index != null &&
        !follow.userPaused &&
        (index != _followedIndex || resumed)) {
      _followedIndex = index;
      _followIntoView();
    }

    if (decorated == null) return _markdown(widget.content);
    final accent = Theme.of(context).colorScheme.primary;
    return _markdown(
      decorated,
      ReadingMark(
        color: accent.withValues(alpha: widget.isDark ? 0.32 : 0.22),
        anchorKey: _markKey,
      ),
    );
  }

  Widget _markdown(String content, [ReadingMark? mark]) => widget.streaming
      ? MarkdownBodyContent(
          content: content,
          isDark: widget.isDark,
          selectable: false,
          readingMark: mark,
        )
      : MarkdownContent(
          content: content,
          isDark: widget.isDark,
          readingMark: mark,
        );

  /// Whether [context]'s box is fully inside its scroll view.
  static bool _onScreen(BuildContext context) {
    final object = context.findRenderObject();
    final position = Scrollable.maybeOf(context)?.position;
    if (object == null || !object.attached || position == null) return false;
    final viewport = RenderAbstractViewport.maybeOf(object);
    if (viewport == null) return false;
    final atTop = viewport.getOffsetToReveal(object, 0).offset;
    final atBottom = viewport.getOffsetToReveal(object, 1).offset;
    return position.pixels >= atBottom - 0.5 && position.pixels <= atTop + 0.5;
  }

  static int _spokenOffset(TtsState s) => readingOffsetOf(
    chunks: s.chunks,
    currentChunkIndex: s.currentChunkIndex,
    spokenCharOffset: s.spokenCharOffset,
  );

  void _followIntoView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final context = _markKey.currentContext;
      if (context == null || Scrollable.maybeOf(context) == null) return;
      if (widget.streaming && _onScreen(context)) return;
      Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }
}

/// The 'Follow reading' chip: shown while a reply is read and the user has
/// scrolled away, and scrolls back to the current sentence (PerfTrack's
/// #sayfollow button).
class ReadAloudFollowButton extends ConsumerWidget {
  const ReadAloudFollowButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speaking = ref.watch(
      ttsProvider.select(
        (s) => s.isSpeaking && !s.isPreview && s.playingMessageId != null,
      ),
    );
    final follow = ref.watch(readingFollowProvider);
    if (!speaking || !follow.userPaused) return const SizedBox.shrink();
    return ActionChip(
      key: const ValueKey('read_aloud_follow'),
      avatar: const Icon(Icons.my_location, size: 16),
      label: Text(AppLocalizations.of(context)!.follow_reading),
      onPressed: () => ref.read(readingFollowProvider.notifier).resume(),
    );
  }
}
