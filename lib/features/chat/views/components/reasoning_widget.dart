import 'package:hugeicons/hugeicons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:localmind/core/theme/colors.dart';

class ReasoningWidget extends ConsumerStatefulWidget {
  final String? reasoningContent;
  final bool isStreaming;
  final bool hasMainContent;

  const ReasoningWidget({
    super.key,
    this.reasoningContent,
    this.isStreaming = false,
    this.hasMainContent = true,
  });

  @override
  ConsumerState<ReasoningWidget> createState() => _ReasoningWidgetState();
}

class _ReasoningWidgetState extends ConsumerState<ReasoningWidget>
    with SingleTickerProviderStateMixin {
  late bool _isExpanded;
  bool _hasUserManuallyToggled = false;
  late AnimationController _animationController;
  late Animation<double> _expandAnimation;

  /// Whether the block is open when the user hasn't toggled it: always in
  /// Full; in 2 lines only for a finished reply whose answer is inside the
  /// thinking.
  bool _openByDefault(ThinkingDisplay mode) =>
      mode == ThinkingDisplay.full ||
      (!widget.isStreaming && !widget.hasMainContent);

  @override
  void initState() {
    super.initState();
    _isExpanded = _openByDefault(
      ref.read(settingsProvider.select((s) => s.thinkingDisplayMode)),
    );
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
    _expandAnimation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.fastOutSlowIn,
    );
    // Rebuild when a fold finishes, to drop the part no longer shown.
    _animationController.addStatusListener((_) {
      if (mounted) setState(() {});
    });
    if (_isExpanded) {
      _animationController.value = 1.0;
    }
  }

  /// Only build what can be seen: the full markdown re-lays out on every
  /// streamed token.
  bool get _buildFull => _isExpanded || _animationController.value > 0;
  bool get _buildPreview => !_isExpanded || _animationController.value < 1;

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void _setExpanded(bool expanded) {
    if (expanded == _isExpanded) return;
    setState(() {
      _isExpanded = expanded;
      if (expanded) {
        _animationController.forward();
      } else {
        _animationController.reverse();
      }
    });
  }

  void _applyDefault() {
    if (_hasUserManuallyToggled) return;
    _setExpanded(
      _openByDefault(
        ref.read(settingsProvider.select((s) => s.thinkingDisplayMode)),
      ),
    );
  }

  @override
  void didUpdateWidget(ReasoningWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isStreaming != oldWidget.isStreaming ||
        widget.hasMainContent != oldWidget.hasMainContent) {
      _applyDefault();
    }
  }

  void _toggleExpand() {
    setState(() {
      _hasUserManuallyToggled = true;
      _isExpanded = !_isExpanded;
      if (_isExpanded) {
        _animationController.forward();
      } else {
        _animationController.reverse();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final hasContent = widget.reasoningContent?.isNotEmpty == true;
    final hidden = ref.watch(settingsProvider.select((s) => s.hideThinking));
    ref.listen(settingsProvider.select((s) => s.thinkingDisplayMode), (_, _) {
      _hasUserManuallyToggled = false;
      _applyDefault();
    });

    if (hidden || (!hasContent && !widget.isStreaming)) {
      return const SizedBox.shrink();
    }

    final reasoningTextColor = Color.lerp(
      isDark ? AppColors.darkPrimaryText : AppColors.lightPrimaryText,
      isDark ? AppColors.darkMutedText : AppColors.lightMutedText,
      0.35,
    )!;

    final reasoningHighlightColor = isDark
        ? AppColors.darkSurface.withValues(alpha: 0.9)
        : const Color(0xFFF4F4F5);

    return Container(
      margin: const EdgeInsets.only(bottom: 12, top: 4),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceInput : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Row
            InkWell(
              onTap: _toggleExpand,
              borderRadius: BorderRadius.circular(11),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedBrain,
                      size: 18,
                      color: isDark
                          ? AppColors.darkMutedText
                          : AppColors.lightMutedText,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      l10n.thinking,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                        color: isDark
                            ? AppColors.darkMutedText
                            : AppColors.lightMutedText,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (widget.isStreaming) ...[
                      SizedBox(
                        width: 10,
                        height: 10,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                    const Spacer(),
                    RotationTransition(
                      turns: Tween(
                        begin: 0.0,
                        end: 0.5,
                      ).animate(_expandAnimation),
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowDown01,
                        size: 18,
                        color: isDark
                            ? AppColors.darkMutedText
                            : AppColors.lightMutedText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Two-line preview while folded: the latest lines while it
            // thinks, the first lines after the reply.
            if (hasContent)
              SizeTransition(
                key: const ValueKey('reasoning_preview'),
                sizeFactor: ReverseAnimation(_expandAnimation),
                child: !_buildPreview
                    ? const SizedBox(width: double.infinity)
                    : GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _toggleExpand,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: ThinkingPreview(
                            text: widget.reasoningContent!,
                            live: widget.isStreaming,
                            style: TextStyle(
                              fontSize: 13,
                              color: reasoningTextColor,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ),
              ),
            // Expandable content
            SizeTransition(
              key: const ValueKey('reasoning_full'),
              sizeFactor: _expandAnimation,
              child: !_buildFull
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          GptMarkdownTheme(
                            gptThemeData: GptMarkdownThemeData(
                              brightness: isDark
                                  ? Brightness.dark
                                  : Brightness.light,
                              highlightColor: reasoningHighlightColor,
                              linkColor: theme.colorScheme.primary,
                            ),
                            child: GptMarkdown(
                              widget.reasoningContent ?? '',
                              style: TextStyle(
                                fontSize: 13,
                                color: reasoningTextColor,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Two lines of the model's thinking as plain text. [live] shows the latest
/// lines in a fixed-height box (so streaming doesn't move the chat); otherwise
/// the first lines, ending in an ellipsis.
class ThinkingPreview extends StatelessWidget {
  const ThinkingPreview({
    super.key,
    required this.text,
    required this.live,
    required this.style,
  });

  static const lines = 2;

  /// Enough of the end of the thinking to fill two lines.
  static const _tailChars = 400;

  final String text;
  final bool live;
  final TextStyle style;

  /// Thinking as one paragraph, without markdown markers.
  static String plain(String text) => text
      .replaceAll(RegExp(r'```[^\n]*'), ' ')
      .replaceAll(
        RegExp(r'^\s{0,3}(#{1,6}|[-*+>]|\d+[.)])\s+', multiLine: true),
        '',
      )
      .replaceAll(RegExp(r'\*{1,3}|`+|~~'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// The end of [text] for the live view, starting at a word.
  static String tail(String text) {
    final flat = plain(text);
    if (flat.length <= _tailChars) return flat;
    var cut = flat.substring(flat.length - _tailChars);
    final space = cut.indexOf(' ');
    if (space >= 0 && space < 40) cut = cut.substring(space + 1);
    return '…$cut';
  }

  @override
  Widget build(BuildContext context) {
    if (!live) {
      return Text(
        plain(text),
        key: const ValueKey('thinking_preview_head'),
        style: style,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
      );
    }
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(style.fontSize ?? 13) *
        (style.height ?? 1.5);
    return SizedBox(
      key: const ValueKey('thinking_preview_live'),
      height: lineHeight * lines,
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x55000000), Color(0xFF000000)],
          stops: [0, 0.5],
        ).createShader(rect),
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.bottomLeft,
            minHeight: 0,
            maxHeight: double.infinity,
            child: Text(tail(text), style: style),
          ),
        ),
      ),
    );
  }
}
