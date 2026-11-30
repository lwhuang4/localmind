import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:localmind/core/theme/colors.dart';
import 'package:localmind/features/chat/data/models/grouped_tool_call.dart';
import 'package:localmind/features/chat/data/tools/tool_event.dart';
import 'package:localmind/features/chat/data/tools/web/web_tool_provider.dart';
import 'package:localmind/l10n/app_localizations.dart';

import 'tool_timeline.dart';

/// "Searched 2× · read 2 pages · 2.4 s" for the calls of one reply.
String summarizeToolCalls(List<GroupedToolCall> calls, AppLocalizations l10n) {
  var searched = 0, pictures = 0, read = 0, used = 0, failed = 0;
  var declined = 0;
  String? running;
  var totalMs = 0;
  for (final call in calls) {
    totalMs += call.durationMs ?? 0;
    switch (call.status) {
      case ToolEventStatus.completed:
        if (call.toolName == WebToolProvider.searchTool) {
          searched++;
        } else if (call.toolName == WebToolProvider.imagesTool) {
          pictures++;
        } else if (call.toolName == WebToolProvider.fetchTool) {
          read++;
        } else {
          used++;
        }
      case ToolEventStatus.failed:
        failed++;
      case ToolEventStatus.rejected:
        declined++;
      case ToolEventStatus.requested ||
          ToolEventStatus.approved ||
          ToolEventStatus.running:
        running = call.toolName == WebToolProvider.searchTool
            ? l10n.tool_summary_searching
            : call.toolName == WebToolProvider.imagesTool
            ? l10n.tool_summary_finding_pictures
            : call.toolName == WebToolProvider.fetchTool
            ? l10n.tool_summary_reading
            : l10n.tool_summary_working;
    }
  }
  final parts = [
    if (searched > 0) l10n.tool_summary_searched(searched),
    if (pictures > 0) l10n.tool_summary_pictures(pictures),
    if (read > 0) l10n.tool_summary_read(read),
    if (used > 0) l10n.tool_summary_used(used),
    ?running,
    if (failed > 0) l10n.tool_summary_failed(failed),
    if (declined > 0) l10n.tool_summary_declined(declined),
    if (totalMs > 0 && running == null)
      '${(totalMs / 1000).toStringAsFixed(1)} s',
  ];
  final text = parts.join(' · ');
  return text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}

/// The tool work of one reply as a single muted line; tap it to see every
/// call ([ToolTimeline]). With [errorsOnly] (the Hidden setting) it shows
/// only when a call failed.
class ToolActivityLine extends StatefulWidget {
  const ToolActivityLine({
    super.key,
    required this.events,
    this.errorsOnly = false,
  });

  final List<ToolEvent> events;
  final bool errorsOnly;

  @override
  State<ToolActivityLine> createState() => _ToolActivityLineState();
}

class _ToolActivityLineState extends State<ToolActivityLine> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final calls = groupToolEvents(widget.events);
    final hasFailure = calls.any(
      (call) => call.status == ToolEventStatus.failed,
    );
    if (calls.isEmpty || (widget.errorsOnly && !hasFailure)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? AppColors.darkMutedText : AppColors.lightMutedText;
    final color = hasFailure ? Theme.of(context).colorScheme.error : muted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          key: const ValueKey('tool_activity_line'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedWrench01,
                  size: 13,
                  color: color,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    summarizeToolCalls(calls, l10n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: color),
                  ),
                ),
                const SizedBox(width: 2),
                HugeIcon(
                  icon: _expanded
                      ? HugeIcons.strokeRoundedArrowDown01
                      : HugeIcons.strokeRoundedArrowRight01,
                  size: 13,
                  color: color,
                ),
              ],
            ),
          ),
        ),
        if (_expanded) ToolTimeline(events: widget.events),
      ],
    );
  }
}
