import 'package:flutter/material.dart';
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
  });

  final String messageId;
  final String content;
  final bool isDark;

  @override
  ConsumerState<TtsReadingMarkdown> createState() => _TtsReadingMarkdownState();
}

class _TtsReadingMarkdownState extends ConsumerState<TtsReadingMarkdown> {
  final GlobalKey _markKey = GlobalKey();
  TtsReadingMap? _map;
  String? _mapSpoken;
  int? _followedIndex;
  int _partId = 0;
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
      if (_followedIndex != null) _followedIndex = null;
      if (follow.userPaused) {
        // Let the next reading follow again.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) ref.read(readingFollowProvider.notifier).reset();
        });
      }
      _wasUserPaused = follow.userPaused;
      return MarkdownContent(content: widget.content, isDark: widget.isDark);
    }

    final spoken = reading.$1;
    if (_map == null || _mapSpoken != spoken) {
      _mapSpoken = spoken;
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
      _partId++;
      _followIntoView();
    }

    if (decorated == null) {
      return MarkdownContent(content: widget.content, isDark: widget.isDark);
    }
    return MarkdownContent(
      content: decorated,
      isDark: widget.isDark,
      readingHighlight: (context, text, style) => _ReadingMark(
        key: ValueKey('$_partId'),
        markKey: _markKey,
        text: text,
        style: style,
        isDark: widget.isDark,
      ),
    );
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
      Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }
}

class _ReadingMark extends StatelessWidget {
  const _ReadingMark({
    super.key,
    required this.markKey,
    required this.text,
    required this.style,
    required this.isDark,
  });

  final Key markKey;
  final String text;
  final TextStyle style;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      key: markKey,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.32 : 0.22),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        key: const ValueKey('tts_reading_mark_text'),
        style: style,
      ),
    );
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
