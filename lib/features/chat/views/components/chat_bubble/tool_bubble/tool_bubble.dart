import 'package:hugeicons/hugeicons.dart';
import 'package:flutter/material.dart';
import 'package:localmind/core/theme/colors.dart';
import 'package:localmind/features/chat/data/models/message.dart';
import 'package:localmind/features/chat/utils/tool_result_format.dart';
import 'package:localmind/l10n/app_localizations.dart';

import 'package:localmind/features/chat/data/tools/web/web_sources.dart';
import '../markdown/themed_gpt_markdown.dart';
import '../markdown/web_image.dart';

/// A tool result in the chat: a one-line card with the tool's name and a
/// short summary that expands to the readable result (search results as
/// links, web pages as text) instead of the raw output.
class ToolBubble extends StatefulWidget {
  const ToolBubble({super.key, required this.message, this.toolName});

  final Message message;

  /// Name of the tool that produced [message], when the calling assistant
  /// message is known.
  final String? toolName;

  @override
  State<ToolBubble> createState() => _ToolBubbleState();
}

class _ToolBubbleState extends State<ToolBubble> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final muted = isDark ? AppColors.darkMutedText : AppColors.lightMutedText;
    final content = widget.message.content;
    final results = parseSearchResults(content);
    final images = [
      for (final source in parseSourceLines(content))
        if (source.isImage) source,
    ];
    final summary = results != null
        ? l10n.tool_results_count(results.length)
        : content.replaceAll(RegExp(r'\s+'), ' ').trim();

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.85,
        ),
        margin: const EdgeInsetsDirectional.only(
          start: 8,
          end: 48,
          top: 4,
          bottom: 4,
        ),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1F2937) : const Color(0xFFEEF2FF),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? const Color(0xFF374151) : const Color(0xFFC7D2FE),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              key: const ValueKey('tool_bubble_header'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedTools,
                      size: 14,
                      color: muted,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      widget.toolName ?? l10n.tool_unknown,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: muted,
                        fontFamily: 'monospace',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ),
                    HugeIcon(
                      icon: _expanded
                          ? HugeIcons.strokeRoundedArrowUp01
                          : HugeIcons.strokeRoundedArrowDown01,
                      size: 16,
                      color: muted,
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded && images.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: WebImageGrid(images: images, tileSize: 80),
              )
            else if (_expanded)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: ThemedGptMarkdown(
                  content: toolResultMarkdown(content),
                  isDark: isDark,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
