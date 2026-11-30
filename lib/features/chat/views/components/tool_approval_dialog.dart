import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/tools/adapters/tool_transport_adapter.dart';
import '../../utils/tool_risk.dart';

/// What the user chose in [ToolApprovalDialog].
typedef ToolApprovalResult = ({bool approved, bool always});

/// Asks whether the model may run [call]. "Always allow this tool" (off by
/// default) applies only when the user approves; a tool whose name says it
/// writes, deletes or sends gets a one-line warning under it.
class ToolApprovalDialog extends StatefulWidget {
  const ToolApprovalDialog({super.key, required this.call});

  final ParsedToolCall call;

  @override
  State<ToolApprovalDialog> createState() => _ToolApprovalDialogState();
}

class _ToolApprovalDialogState extends State<ToolApprovalDialog> {
  bool _always = false;

  void _close(bool approved) => Navigator.of(
    context,
  ).pop<ToolApprovalResult>((approved: approved, always: approved && _always));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final risky = isRiskyTool(widget.call.name);
    return ShadDialog.alert(
      title: Text('${l10n.execute_tool_title}: ${widget.call.name}?'),
      description: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.execute_tool_request_desc),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                const JsonEncoder.withIndent(
                  '  ',
                ).convert(widget.call.arguments),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Shad dialogs have no Material; the checkbox and ink need one.
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey('tool_always_allow_checkbox'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => setState(() => _always = !_always),
              child: Row(
                children: [
                  Checkbox(
                    value: _always,
                    onChanged: (value) => setState(() => _always = value!),
                    visualDensity: VisualDensity.compact,
                  ),
                  Expanded(child: Text(l10n.tool_always_allow_checkbox)),
                ],
              ),
            ),
          ),
          if (risky)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 12, top: 2),
              child: Text(
                l10n.tool_always_allow_risky,
                key: const ValueKey('tool_always_allow_warning'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
        ],
      ),
      actions: [
        ShadButton.outline(
          key: const ValueKey('tool_reject_button'),
          child: Text(l10n.reject),
          onPressed: () => _close(false),
        ),
        ShadButton(
          key: const ValueKey('tool_approve_button'),
          child: Text(l10n.approve),
          onPressed: () => _close(true),
        ),
      ],
    );
  }
}
