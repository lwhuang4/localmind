import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/core/storage/entities.dart';
import 'package:localmind/core/storage/objectbox_store.dart';
import 'package:localmind/features/chat/data/models/message.dart';
import 'package:localmind/features/conversations/data/models/conversation.dart';
import 'package:localmind/features/conversations/providers/conversation_providers.dart';
import 'package:localmind/features/conversations/views/components/delete_chats_dialog.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:localmind/l10n/app_localizations_en.dart';
import 'package:localmind/objectbox.g.dart';

final _at = DateTime.utc(2026, 12, 2);

Conversation _chat(String id, {bool pinned = false, String? folder}) =>
    Conversation(
      id: id,
      title: 'Chat $id',
      createdAt: _at,
      updatedAt: _at,
      isPinned: pinned,
      folderId: folder,
    );

Message _message(String id, String chat) => Message(
  id: id,
  conversationId: chat,
  role: MessageRole.user,
  content: 'hello $id',
  createdAt: _at,
);

void main() {
  final l10n = AppLocalizationsEn();

  group('which chats go', () {
    final view = [_chat('a'), _chat('p', pinned: true), _chat('b')];

    test('pinned chats are kept unless included', () {
      expect(chatsToDeleteInView(view, includePinned: false).map((c) => c.id), [
        'a',
        'b',
      ]);
      expect(chatsToDeleteInView(view, includePinned: true).map((c) => c.id), [
        'a',
        'p',
        'b',
      ]);
    });

    test('the menu item names the view', () {
      String label({String? folderId, String? name, bool narrowed = false}) =>
          deleteViewLabel(
            l10n,
            count: 12,
            folderId: folderId,
            folderName: name,
            narrowed: narrowed,
          );
      expect(label(), 'Delete all 12 chats');
      expect(label(folderId: 'f1', name: 'Work'), 'Delete 12 chats in Work');
      expect(label(folderId: ''), 'Delete 12 unfiled chats');
      expect(label(narrowed: true), 'Delete 12 matching chats');
      expect(
        deleteViewLabel(
          l10n,
          count: 1,
          folderId: null,
          folderName: null,
          narrowed: false,
        ),
        'Delete 1 chat',
      );
      expect(
        label(folderId: 'f1', name: 'Work', narrowed: true),
        'Delete 12 matching chats',
      );
    });
  });

  group('the confirmation', () {
    Future<List<String>?> show(
      WidgetTester tester,
      List<Conversation> view, {
      bool tickPinned = false,
      bool confirm = true,
    }) async {
      List<String>? result;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<List<String>>(
                  context: context,
                  builder: (_) => DeleteChatsDialog(view: view),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      if (tickPinned) {
        await tester.tap(
          find.byKey(const ValueKey('delete_chats_include_pinned')),
        );
        await tester.pump();
      }
      await tester.tap(find.text(confirm ? 'Delete' : 'Cancel'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('shows the count and keeps pinned chats', (tester) async {
      final view = [_chat('a'), _chat('p', pinned: true), _chat('b')];
      final ids = await show(tester, view);
      expect(ids, ['a', 'b']);
    });

    testWidgets('"Include pinned" deletes them too', (tester) async {
      final view = [_chat('a'), _chat('p', pinned: true)];
      await tester.pumpWidget(const SizedBox());
      final ids = await show(tester, view, tickPinned: true);
      expect(ids, ['a', 'p']);
    });

    testWidgets('the wording and the red button', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: DeleteChatsDialog(
              view: [_chat('a'), _chat('b'), _chat('p', pinned: true)],
            ),
          ),
        ),
      );
      expect(find.text('Delete 2 chats?'), findsOneWidget);
      expect(find.textContaining("This can't be undone."), findsOneWidget);
      expect(find.text('Include 1 pinned chat'), findsOneWidget);
      final button = tester.widget<TextButton>(
        find.byKey(const ValueKey('delete_chats_confirm')),
      );
      expect(button.style!.foregroundColor!.resolve(const {}), Colors.red);
      await tester.tap(
        find.byKey(const ValueKey('delete_chats_include_pinned')),
      );
      await tester.pump();
      expect(find.text('Delete 3 chats?'), findsOneWidget);
    });

    testWidgets('cancel deletes nothing; only pinned and unticked: disabled', (
      tester,
    ) async {
      expect(await show(tester, [_chat('a')], confirm: false), isNull);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: DeleteChatsDialog(view: [_chat('p', pinned: true)]),
          ),
        ),
      );
      final button = tester.widget<TextButton>(
        find.byKey(const ValueKey('delete_chats_confirm')),
      );
      expect(button.onPressed, isNull);
      expect(find.text('No chats to delete'), findsOneWidget);
    });
  });

  group('deleting in the database', () {
    Store? store;
    Directory? dir;
    String? skip;

    setUpAll(() async {
      try {
        dir = Directory.systemTemp.createTempSync('lm_delete_chats');
        store = await openStore(directory: dir!.path);
      } catch (e) {
        // Needs the ObjectBox library on the host (see docs.objectbox.io).
        skip = 'ObjectBox native library not available: $e';
      }
    });
    tearDownAll(() {
      store?.close();
      dir?.deleteSync(recursive: true);
    });

    test(
      'removes the chats and their messages; others and folders stay',
      () async {
        if (skip != null) {
          markTestSkipped(skip!);
          return;
        }
        final db = ObjectBoxStore.fromStore(store!);
        for (final c in [
          _chat('a', folder: 'work'),
          _chat('b', folder: 'work'),
          _chat('keep'),
        ]) {
          db.conversationBox.put(ConversationEntity.fromDomain(c));
        }
        for (final m in [
          _message('m1', 'a'),
          _message('m2', 'a'),
          _message('m3', 'b'),
          _message('m4', 'keep'),
        ]) {
          db.messageBox.put(MessageEntity.fromDomain(m));
        }
        final folders = db.store.box<ConversationFolderEntity>().count();

        final container = ProviderContainer.test(
          overrides: [databaseProvider.overrideWithValue(db)],
        );
        await container.read(conversationsProvider.future);
        await container
            .read(conversationsProvider.notifier)
            .deleteConversations(['a', 'b']);

        expect(
          container.read(conversationsProvider).requireValue.map((c) => c.id),
          ['keep'],
        );
        expect(db.messageBox.getAll().map((m) => m.toDomain().id), ['m4']);
        expect(db.store.box<ConversationFolderEntity>().count(), folders);
      },
    );
  });
}
