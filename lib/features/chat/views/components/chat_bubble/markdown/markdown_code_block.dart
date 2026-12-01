import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/highlighter_provider.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/svg_preview.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:syntax_highlight/syntax_highlight.dart';

const _monoFontFamily = 'monospace';
const _monoFallback = ['Menlo', 'Roboto Mono', 'Courier'];

/// Fence labels models commonly use for the grammars the highlighter has.
const _languageAliases = {
  'js': 'javascript',
  'jsx': 'javascript',
  'mjs': 'javascript',
  'ts': 'typescript',
  'tsx': 'typescript',
  'py': 'python',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'rs': 'rust',
  'golang': 'go',
  'yml': 'yaml',
  'jsonc': 'json',
  'htm': 'html',
  'xml': 'html',
};

/// Normalizes a fence info string ("Python title=x") to the grammar name
/// the highlighter knows, or null when it has no grammar for it.
String? highlighterLanguageFor(String infoString) {
  final label = infoString.trim().split(RegExp(r'\s+')).first.toLowerCase();
  final language = _languageAliases[label] ?? label;
  return supportedHighlighterLanguages.contains(language) ? language : null;
}

/// A fenced code block: language label, copy button, and syntax-highlighted
/// code that scrolls sideways instead of wrapping. A finished block holding
/// one SVG document also shows the rendered picture above the code.
class MarkdownCodeBlock extends ConsumerStatefulWidget {
  const MarkdownCodeBlock({
    super.key,
    required this.language,
    required this.code,
    required this.isDark,
    this.closed = true,
  });

  /// The fence's info string, e.g. "dart" or "python title=main.py".
  final String language;
  final String code;
  final bool isDark;

  /// Whether the closing fence has arrived; false while it streams in.
  final bool closed;

  @override
  ConsumerState<MarkdownCodeBlock> createState() => _MarkdownCodeBlockState();
}

class _MarkdownCodeBlockState extends ConsumerState<MarkdownCodeBlock> {
  String? _svgSource;
  SanitizedSvg? _svg;
  bool _showCode = false;
  bool _previewFailed = false;

  /// The sanitized SVG for a previewable block, worked out once per source.
  SanitizedSvg? _svgFor(String source) {
    if (!isPreviewableSvgBlock(language, source, closed: widget.closed)) {
      return null;
    }
    if (_svgSource != source) {
      _svgSource = source;
      _svg = sanitizeSvg(source);
      _previewFailed = false;
    }
    return _svg;
  }

  String get language => widget.language;

  @override
  Widget build(BuildContext context) {
    final code = widget.code;
    final isDark = widget.isDark;
    final themeName = ref.watch(
      settingsProvider.select(
        (s) => isDark ? s.codeThemeDark : s.codeThemeLight,
      ),
    );
    final themes = ref.watch(highlighterThemesProvider).value;
    final darkCode = themeName == SyntaxThemeName.dark;
    final colors = CodeBlockColors(isDark: darkCode);
    final label = language.trim().split(RegExp(r'\s+')).first;
    // Models often end the code with a newline before the closing fence.
    final source = code.endsWith('\n')
        ? code.substring(0, code.length - 1)
        : code;

    final svg = _svgFor(source);
    final previewable = svg != null && svg.ok && !_previewFailed;
    final showCode = svg == null || !previewable || _showCode;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CodeBlockHeader(
            label: label,
            code: source,
            colors: colors,
            actions: [
              if (previewable)
                CodeBlockHeaderButton(
                  key: const ValueKey('svg_code_toggle'),
                  label: _showCode ? 'Hide code' : 'Show code',
                  icon: HugeIcons.strokeRoundedSourceCode,
                  colors: colors,
                  onPressed: () => setState(() => _showCode = !_showCode),
                ),
            ],
          ),
          if (previewable)
            SvgPreview(
              svg: svg,
              onError: () {
                if (mounted) setState(() => _previewFailed = true);
              },
            )
          else if (svg != null)
            SvgPreviewUnavailable(
              reason: _previewFailed ? null : svg.error,
              color: colors.muted,
            ),
          if (showCode)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: HighlightedCode(
                code: source,
                language: highlighterLanguageFor(language),
                theme: themes == null
                    ? null
                    : (darkCode ? themes.dark : themes.light),
                color: colors.text,
              ),
            ),
        ],
      ),
    );
  }
}

class CodeBlockColors {
  const CodeBlockColors({required this.isDark});

  final bool isDark;

  Color get background =>
      isDark ? const Color(0xFF1E1E1E) : const Color(0xFFF6F6F7);
  Color get header =>
      isDark ? const Color(0xFF2A2A2A) : const Color(0xFFEDEDEF);
  Color get border =>
      isDark ? const Color(0xFF3A3A3A) : const Color(0xFFE2E2E5);
  Color get text => isDark ? const Color(0xFFD4D4D4) : const Color(0xFF24292F);
  Color get muted => isDark ? const Color(0xFFA1A1AA) : const Color(0xFF52525B);
}

class CodeBlockHeader extends StatefulWidget {
  const CodeBlockHeader({
    super.key,
    required this.label,
    required this.code,
    required this.colors,
    this.actions = const [],
  });

  final String label;
  final String code;
  final CodeBlockColors colors;

  /// Extra buttons shown before Copy.
  final List<Widget> actions;

  @override
  State<CodeBlockHeader> createState() => _CodeBlockHeaderState();
}

class _CodeBlockHeaderState extends State<CodeBlockHeader> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = widget.colors;
    final labelStyle = TextStyle(
      fontFamily: _monoFontFamily,
      fontFamilyFallback: _monoFallback,
      fontSize: 12,
      color: colors.muted,
    );

    return Container(
      height: 36,
      color: colors.header,
      padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.label,
              style: labelStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ...widget.actions,
          TextButton.icon(
            onPressed: _copy,
            style: TextButton.styleFrom(
              foregroundColor: colors.muted,
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: codeBlockButtonTextStyle(context),
            ),
            icon: HugeIcon(
              icon: _copied
                  ? HugeIcons.strokeRoundedTick01
                  : HugeIcons.strokeRoundedCopy01,
              size: 15,
              color: colors.muted,
            ),
            label: Text(_copied ? l10n.copied : l10n.copy),
          ),
        ],
      ),
    );
  }
}

/// The header buttons' label style, in the app's font.
TextStyle codeBlockButtonTextStyle(BuildContext context) =>
    (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).copyWith(
      fontSize: 12.5,
    );

/// A small text button styled like the header's Copy button.
class CodeBlockHeaderButton extends StatelessWidget {
  const CodeBlockHeaderButton({
    super.key,
    required this.label,
    required this.icon,
    required this.colors,
    required this.onPressed,
  });

  final String label;
  final List<List<dynamic>> icon;
  final CodeBlockColors colors;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: colors.muted,
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: codeBlockButtonTextStyle(context),
    ),
    icon: HugeIcon(icon: icon, size: 15, color: colors.muted),
    label: Text(label),
  );
}

/// Code text, syntax-highlighted when [language] has a grammar and the
/// highlighter themes have loaded; plain monospace otherwise.
class HighlightedCode extends StatelessWidget {
  const HighlightedCode({
    super.key,
    required this.code,
    required this.language,
    required this.theme,
    required this.color,
  });

  final String code;
  final String? language;
  final HighlighterTheme? theme;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontFamily: _monoFontFamily,
      fontFamilyFallback: _monoFallback,
      fontSize: 13,
      height: 1.5,
      color: color,
    );

    return Text.rich(
      TextSpan(style: style, children: [_highlight()]),
      softWrap: false,
    );
  }

  InlineSpan _highlight() {
    final language = this.language;
    final theme = this.theme;
    if (language == null || theme == null) return TextSpan(text: code);
    try {
      return Highlighter(language: language, theme: theme).highlight(code);
    } catch (_) {
      // A grammar that wasn't initialized or chokes on partial input.
      return TextSpan(text: code);
    }
  }
}
