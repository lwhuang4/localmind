import 'package:flutter/material.dart';
import 'package:gpt_markdown/custom_widgets/markdown_config.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:localmind/core/theme/colors.dart';
import 'package:localmind/features/chat/data/tools/inline_tool_calls.dart';
import 'package:localmind/features/chat/data/tools/web/web_sources.dart';
import 'package:localmind/features/chat/utils/markdown_html.dart';
import 'package:localmind/features/chat/utils/markdown_latex.dart';
import 'package:localmind/features/chat/utils/markdown_tables.dart';
import 'package:localmind/features/chat/views/components/audio_player_widget.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:url_launcher/url_launcher.dart';
import 'markdown_code_block.dart';
import 'markdown_table.dart';
import 'web_image.dart';
import 'package:localmind/features/tts/utils/tts_reading.dart'
    show readingMarkStart, readingMarkEnd;

class ThemedGptMarkdown extends StatelessWidget {
  const ThemedGptMarkdown({
    super.key,
    required this.content,
    required this.isDark,
    required this.style,
    this.convertHtml = true,
    this.onAccent = false,
    this.readingMark,
  });

  final String content;
  final bool isDark;
  final TextStyle style;

  /// Rewrite HTML tags in [content] as markdown (see [normalizeInlineHtml])
  /// and hide `<tool_call>` markup a model printed instead of calling a tool.
  final bool convertHtml;

  /// While a reply is read aloud, the sentence being spoken arrives wrapped
  /// in [readingMarkStart]/[readingMarkEnd]; this draws it with a background
  /// (its own markdown kept) and an anchor to scroll to (t87 E).
  final ReadingMark? readingMark;

  /// Drawn on a solid coloured fill (the user's bubble): links white and
  /// underlined, inline code on a dark chip, quote bars light, and code
  /// blocks and tables in their dark style.
  final bool onAccent;

  static const _lightLinkColor = Color(0xFF1D4ED8);
  static const _darkLinkColor = Color(0xFF7AB4FF);

  static Future<void> _openLink(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        !const {'http', 'https', 'mailto'}.contains(uri.scheme)) {
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  static bool _isAudioUrl(String url) {
    final lower = url.toLowerCase();
    return lower.endsWith('.mp3') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.ogg') ||
        lower.endsWith('.flac') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.wma') ||
        lower.endsWith('.opus');
  }

  @override
  Widget build(BuildContext context) {
    final dark = isDark || onAccent;
    final gptTheme = GptMarkdownThemeData(
      brightness: dark ? Brightness.dark : Brightness.light,
      highlightColor: isDark
          ? const Color(0xFF334155)
          : const Color(0xFFDBEAFE),
      linkColor: onAccent
          ? AppColors.onUserBubble
          : isDark
          ? _darkLinkColor
          : _lightLinkColor,
      linkHoverColor: onAccent
          ? AppColors.onUserBubble
          : isDark
          ? _darkLinkColor
          : _lightLinkColor,
      hrLineColor: onAccent
          ? Colors.white54
          : isDark
          ? const Color(0xFF334155)
          : const Color(0xFFE2E8F0),
      hrLineThickness: 1.0,
      h1: style.copyWith(fontSize: 24, fontWeight: FontWeight.w700),
      h2: style.copyWith(fontSize: 21, fontWeight: FontWeight.w700),
      h3: style.copyWith(fontSize: 19, fontWeight: FontWeight.w600),
      h4: style.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
      h5: style.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
      h6: style.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
    );

    // The Sources footer the app adds is drawn by [SourcesFooter], one even
    // row per entry; gpt_markdown lays such lines out inconsistently.
    final split = splitSourcesFooter(content);
    final body = split?.body ?? content;
    final sources = split == null
        ? footerSourceLinks(content)
        : {for (final source in split.sources) '${source.number}': source.url};
    final markdown = GptMarkdownTheme(
      gptThemeData: gptTheme,
      child: GptMarkdown(
        normalizeDollarLatex(
          normalizeMarkdownTables(
            convertHtml
                ? normalizeInlineHtml(extractInlineToolCalls(body).text)
                : content,
          ),
        ),
        style: style,
        followLinkColor: true,
        imageBuilder: _buildImageOrAudio,
        codeBuilder: (context, name, code, closed) => MarkdownCodeBlock(
          language: name,
          code: code,
          isDark: dark,
          closed: closed,
        ),
        highlightBuilder: (context, text, style) => MarkdownInlineCode(
          text: text,
          style: style,
          isDark: dark,
          onAccent: onAccent,
        ),
        inlineComponents: readingMark == null
            ? null
            : [
                ReadingMarkMd(readingMark!),
                ...MarkdownComponent.inlineComponents,
              ],
        tableBuilder: (context, rows, textStyle, config) => MarkdownTable(
          rows: rows,
          style: textStyle,
          config: config,
          isDark: dark,
        ),
        // gpt_markdown turns any `[digits]` into a citation chip, which
        // mangles code like `arr[0]`. Plain text, except a number listed in
        // the reply's Sources footer, which opens its page.
        sourceTagBuilder: (context, content, _) {
          final url = sources[content];
          if (url == null) return Text('[$content]', style: style);
          return GestureDetector(
            key: ValueKey('source_tag_$content'),
            onTap: () => _openLink(url),
            child: Text(
              '[$content]',
              style: style.copyWith(color: gptTheme.linkColor),
            ),
          );
        },
        onLinkTap: (url, title) {
          if (_isAudioUrl(url) && context.mounted) {
            showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                contentPadding: const EdgeInsets.all(16),
                content: AudioPlayerWidget(source: url),
              ),
            );
            return;
          }
          _openLink(url);
        },
      ),
    );
    final withFooter = split == null
        ? markdown
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              markdown,
              SourcesFooter(
                sources: split.sources,
                style: style,
                linkColor: gptTheme.linkColor,
                onOpen: _openLink,
              ),
            ],
          );
    if (!onAccent) return withFooter;
    // gpt_markdown draws the quote bar in the theme's onSurfaceVariant.
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          onSurfaceVariant: Colors.white70,
        ),
      ),
      child: withFooter,
    );
  }

  Widget _buildImageOrAudio(
    BuildContext context,
    String url,
    double? width,
    double? height,
  ) {
    if (_isAudioUrl(url)) {
      return AudioPlayerWidget(source: url, height: 56);
    }
    return MarkdownWebImage(url: url, width: width, height: height);
  }
}

/// The numbered Sources list under a web answer: each entry is one row,
/// "[n] title · domain", that wraps as a paragraph and opens the page.
class SourcesFooter extends StatelessWidget {
  const SourcesFooter({
    super.key,
    required this.sources,
    required this.style,
    required this.linkColor,
    required this.onOpen,
  });

  final List<WebSource> sources;
  final TextStyle style;
  final Color linkColor;
  final Future<void> Function(String url) onOpen;

  @override
  Widget build(BuildContext context) {
    final muted = (style.color ?? Colors.grey).withValues(alpha: 0.65);
    final rowStyle = style.copyWith(
      fontSize: (style.fontSize ?? 15) - 1,
      height: 1.4,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            AppLocalizations.of(context)?.sources_heading ?? 'Sources',
            style: style.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          for (final source in sources)
            InkWell(
              key: ValueKey('source_row_${source.number}'),
              onTap: () => onOpen(source.url),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text.rich(
                  TextSpan(
                    style: rowStyle,
                    children: [
                      TextSpan(
                        text: '[${source.number}] ',
                        style: TextStyle(color: linkColor),
                      ),
                      TextSpan(
                        text: source.title,
                        style: TextStyle(
                          color: linkColor,
                          decoration: TextDecoration.underline,
                          decorationColor: linkColor,
                        ),
                      ),
                      TextSpan(
                        text: ' · ${source.domain}',
                        style: TextStyle(color: muted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class MarkdownContent extends StatelessWidget {
  const MarkdownContent({
    super.key,
    required this.content,
    required this.isDark,
    this.readingMark,
  });

  final String content;
  final bool isDark;

  /// See [ThemedGptMarkdown.readingMark].
  final ReadingMark? readingMark;

  @override
  Widget build(BuildContext context) {
    return MarkdownBodyContent(
      content: content,
      isDark: isDark,
      readingMark: readingMark,
    );
  }
}

/// Renders formatted markdown body content.
///
/// Set [selectable] to false during active streaming to prevent Flutter
/// SelectionContainer concurrent modification crashes while the widget
/// tree is rapidly mutating (Issue #80).
class MarkdownBodyContent extends StatelessWidget {
  const MarkdownBodyContent({
    super.key,
    required this.content,
    required this.isDark,
    this.selectable = true,
    this.readingMark,
  });

  final String content;
  final bool isDark;
  final bool selectable;

  /// See [ThemedGptMarkdown.readingMark].
  final ReadingMark? readingMark;

  @override
  Widget build(BuildContext context) {
    final markdown = ThemedGptMarkdown(
      content: content,
      isDark: isDark,
      readingMark: readingMark,
      style: TextStyle(
        color: isDark ? Colors.white : Colors.black,
        fontSize: 15,
        height: 1.5,
      ),
    );

    if (!selectable) {
      return markdown;
    }

    return SelectionArea(child: markdown);
  }
}

/// Inline `code`: monospace on a subtle chip, instead of gpt_markdown's
/// default bold text on a highlight colour.
class MarkdownInlineCode extends StatelessWidget {
  const MarkdownInlineCode({
    super.key,
    required this.text,
    required this.style,
    required this.isDark,
    this.onAccent = false,
  });

  final String text;
  final TextStyle style;
  final bool isDark;

  /// On the user's coloured bubble: a translucent dark chip, white text.
  final bool onAccent;

  @override
  Widget build(BuildContext context) {
    final fontSize = (style.fontSize ?? 15) * 0.88;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: onAccent
            ? AppColors.userBubbleCode
            : isDark
            ? const Color(0xFF2E2E2E)
            : const Color(0xFFF0F0F2),
        borderRadius: BorderRadius.circular(5),
        border: onAccent
            ? null
            : Border.all(
                color: isDark
                    ? const Color(0xFF3F3F3F)
                    : const Color(0xFFE2E2E5),
              ),
      ),
      child: Text(
        text,
        style: style.copyWith(
          color: onAccent ? AppColors.onUserBubble : null,
          fontFamily: 'monospace',
          fontFamilyFallback: const ['Menlo', 'Roboto Mono', 'Courier'],
          fontSize: fontSize,
          height: 1.3,
          fontWeight: FontWeight.w400,
        ),
      ),
    );
  }
}

/// How the sentence being read aloud is drawn.
class ReadingMark {
  const ReadingMark({required this.color, required this.anchorKey});

  /// Its background.
  final Color color;

  /// On a zero-width box at its start, to scroll it into view.
  final Key anchorKey;
}

/// Draws [readingMarkStart]…[readingMarkEnd] as ordinary text with a
/// background: bold, links and inline code inside keep their own look, and
/// it wraps with the paragraph (t87 E review: the backtick version turned the
/// sentence into an inline-code box and real inline code into highlights).
class ReadingMarkMd extends InlineMd {
  ReadingMarkMd(this.mark);

  final ReadingMark mark;

  @override
  RegExp get exp =>
      RegExp('$readingMarkStart(.+?)$readingMarkEnd', dotAll: true);

  @override
  InlineSpan span(
    BuildContext context,
    String text,
    final GptMarkdownConfig config,
  ) {
    final inner = exp.firstMatch(text.trim())?[1] ?? '';
    final style = (config.style ?? const TextStyle()).copyWith(
      backgroundColor: mark.color,
    );
    return TextSpan(
      style: style,
      children: [
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: KeyedSubtree(
            key: const ValueKey('tts_reading_mark'),
            child: SizedBox(
              key: mark.anchorKey,
              width: 0,
              height: (style.fontSize ?? 15) * 1.2,
            ),
          ),
        ),
        ...MarkdownComponent.generate(
          context,
          inner,
          config.copyWith(style: style),
          false,
        ),
      ],
    );
  }
}
