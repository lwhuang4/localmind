import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/utils/system_insets.dart';
import 'package:localmind/l10n/app_localizations.dart';

import '../../chat/utils/tool_risk.dart';

/// The tools the user chose to always allow, each with a remove button,
/// plus "Reset all", and the web-tools switch that also skips the prompt.
class ToolApprovalsPage extends ConsumerWidget {
  const ToolApprovalsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final tools = settings.alwaysAllowedTools;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.tool_approvals),
        actions: [
          if (tools.isNotEmpty)
            TextButton(
              key: const ValueKey('tool_approvals_reset'),
              onPressed: notifier.clearAllowedTools,
              child: Text(l10n.tool_approvals_reset),
            ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          24 + bottomSystemInset(context),
        ),
        children: [
          Text(
            l10n.tool_approvals_desc,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
          const SizedBox(height: 12),
          if (tools.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                l10n.tool_approvals_empty,
                key: const ValueKey('tool_approvals_empty'),
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            )
          else
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final tool in tools)
                    ListTile(
                      key: ValueKey('tool_approval_$tool'),
                      leading: HugeIcon(
                        icon: isRiskyTool(tool)
                            ? HugeIcons.strokeRoundedAlert02
                            : HugeIcons.strokeRoundedTick02,
                        size: 18,
                        color: isRiskyTool(tool)
                            ? theme.colorScheme.error
                            : muted,
                      ),
                      title: Text(
                        // Wrap long names after "." and "_", not mid-word.
                        tool.replaceAllMapped(
                          RegExp('([._])'),
                          (m) => '${m[1]}\u200B',
                        ),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                        ),
                      ),
                      trailing: IconButton(
                        key: ValueKey('tool_approval_remove_$tool'),
                        tooltip: l10n.tool_approvals_remove(tool),
                        onPressed: () => notifier.removeAllowedTool(tool),
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedDelete02,
                          size: 18,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          SwitchListTile.adaptive(
            key: const ValueKey('tool_approvals_web_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.web_tools_auto_approve),
            subtitle: Text(l10n.web_tools_auto_approve_desc),
            value: settings.webToolsAutoApprove,
            onChanged: notifier.setWebToolsAutoApprove,
          ),
        ],
      ),
    );
  }
}
