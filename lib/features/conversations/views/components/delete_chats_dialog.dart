import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:localmind/features/chat/providers/chat_providers.dart';
import 'package:localmind/features/conversations/data/models/conversation.dart';
import 'package:localmind/features/conversations/providers/conversation_providers.dart';
import 'package:localmind/l10n/app_localizations.dart';

/// Asks before deleting the chats of the current history view; pinned
/// chats stay unless "Include pinned" is ticked. Deletes them like the
/// single-chat delete and shows "Deleted N chats".
Future<void> confirmDeleteChatsInView(
  BuildContext context,
  WidgetRef ref,
  List<Conversation> view,
) async {
  final ids = await showDialog<List<String>>(
    context: context,
    builder: (context) => DeleteChatsDialog(view: view),
  );
  if (ids == null || ids.isEmpty) return;
  await deleteChats(ref, ids);
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      content: Text(AppLocalizations.of(context)!.deleted_chats(ids.length)),
    ),
  );
}

/// Stops replies still generating (so none writes into a deleted chat),
/// then deletes the chats.
Future<void> deleteChats(WidgetRef ref, List<String> ids) async {
  final chat = ref.read(chatProvider.notifier);
  for (final id in ids) {
    await chat.cancelGenerationFor(id);
  }
  await ref.read(conversationsProvider.notifier).deleteConversations(ids);
}

/// Pops with the ids to delete, or null.
class DeleteChatsDialog extends StatefulWidget {
  const DeleteChatsDialog({super.key, required this.view});

  final List<Conversation> view;

  @override
  State<DeleteChatsDialog> createState() => _DeleteChatsDialogState();
}

class _DeleteChatsDialogState extends State<DeleteChatsDialog> {
  bool _includePinned = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final pinned = widget.view.where((c) => c.isPinned).length;
    final doomed = chatsToDeleteInView(
      widget.view,
      includePinned: _includePinned,
    );
    return AlertDialog(
      key: const ValueKey('delete_chats_dialog'),
      title: Text(l10n.delete_chats_title(doomed.length)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.delete_chats_body),
          if (pinned > 0) ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const ValueKey('delete_chats_include_pinned'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              value: _includePinned,
              onChanged: (v) => setState(() => _includePinned = v ?? false),
              title: Text(l10n.delete_chats_include_pinned(pinned)),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        TextButton(
          key: const ValueKey('delete_chats_confirm'),
          onPressed: doomed.isEmpty
              ? null
              : () => Navigator.pop(context, [for (final c in doomed) c.id]),
          style: TextButton.styleFrom(foregroundColor: Colors.red),
          child: Text(l10n.delete),
        ),
      ],
    );
  }
}

/// The menu wording for the current view.
String deleteViewLabel(
  AppLocalizations l10n, {
  required int count,
  required String? folderId,
  required String? folderName,
  required bool narrowed,
}) {
  if (narrowed) return l10n.delete_view_matching(count);
  if (folderId == null) return l10n.delete_view_all(count);
  if (folderId.isEmpty) return l10n.delete_view_unfiled(count);
  return l10n.delete_view_folder(count, folderName ?? '');
}
