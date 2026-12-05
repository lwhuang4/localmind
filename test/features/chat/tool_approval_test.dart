import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/core/theme/app_theme.dart';
import 'package:localmind/features/chat/data/tools/adapters/tool_transport_adapter.dart';
import 'package:localmind/features/chat/utils/tool_risk.dart';
import 'package:localmind/features/chat/views/components/tool_approval_dialog.dart';
import 'package:localmind/features/cloud_sync/data/models/cloud_sync_models.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/settings/views/tool_approvals_page.dart';
import 'package:localmind/features/stt/utils/speech_text.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget home) => ShadTheme(
  data: AppTheme.lightShadTheme,
  child: MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  ),
);

/// Opens the dialog for [tool] and returns what the user chose.
Future<ToolApprovalResult?> _decide(
  WidgetTester tester,
  String tool, {
  required bool tick,
  required bool approve,
}) async {
  ToolApprovalResult? result;
  await tester.pumpWidget(
    _app(
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await showShadDialog<ToolApprovalResult>(
                context: context,
                builder: (_) => ToolApprovalDialog(
                  call: ParsedToolCall(
                    id: '1',
                    name: tool,
                    arguments: const {},
                  ),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(find.text("Always allow this tool (don't ask again)"), findsOneWidget);
  if (tick) {
    await tester.tap(find.byKey(const ValueKey('tool_always_allow_checkbox')));
    await tester.pump();
  }
  await tester.tap(
    find.byKey(
      ValueKey(approve ? 'tool_approve_button' : 'tool_reject_button'),
    ),
  );
  await tester.pumpAndSettle();
  return result;
}

class _Settings extends SettingsNotifier {
  _Settings(this._initial);
  final AppSettings _initial;

  @override
  AppSettings build() => _initial;
}

void main() {
  group('approval dialog', () {
    testWidgets('approve with the box ticked asks to always allow', (
      tester,
    ) async {
      final result = await _decide(
        tester,
        'calendar.list_calendars',
        tick: true,
        approve: true,
      );
      expect(result, (approved: true, always: true));
    });

    testWidgets('the box is off by default', (tester) async {
      final result = await _decide(
        tester,
        'calendar.list_calendars',
        tick: false,
        approve: true,
      );
      expect(result, (approved: true, always: false));
    });

    testWidgets('reject with the box ticked allows nothing', (tester) async {
      final result = await _decide(
        tester,
        'calendar.list_calendars',
        tick: true,
        approve: false,
      );
      expect(result, (approved: false, always: false));
    });

    testWidgets('a tool that writes shows a warning; a read-only one not', (
      tester,
    ) async {
      final warning = find.byKey(const ValueKey('tool_always_allow_warning'));
      await tester.pumpWidget(
        _app(
          const Scaffold(
            body: ToolApprovalDialog(
              call: ParsedToolCall(
                id: '1',
                name: 'calendar.create_event',
                arguments: {},
              ),
            ),
          ),
        ),
      );
      expect(warning, findsOneWidget);
      await tester.pumpWidget(
        _app(
          const Scaffold(
            body: ToolApprovalDialog(
              call: ParsedToolCall(
                id: '1',
                name: 'calendar.list_calendars',
                arguments: {},
              ),
            ),
          ),
        ),
      );
      expect(warning, findsNothing);
    });
  });

  test('risk is read from the verbs in the tool name', () {
    for (final risky in [
      'calendar.create_event',
      'calendar.delete_event',
      'gmail.sendMessage',
      'fs.write_file',
      'shell.run',
    ]) {
      expect(isRiskyTool(risky), isTrue, reason: risky);
    }
    for (final safe in [
      'calendar.list_calendars',
      'calendar.list_events',
      'web.search',
      'web.fetch',
      'location.get_current_location',
      'calc.add',
      'image.edit',
      'image.upscale',
    ]) {
      expect(isRiskyTool(safe), isFalse, reason: safe);
    }
  });

  testWidgets('Settings lists allowed tools; remove and reset work', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settingsProvider.overrideWith(
          () => _Settings(
            AppSettings(
              alwaysAllowedTools: const [
                'calendar.list_calendars',
                'calendar.create_event',
                'web.images',
              ],
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _app(const ToolApprovalsPage()),
      ),
    );

    expect(find.textContaining('list_\u200Bcalendars'), findsOneWidget);
    expect(find.textContaining('create_\u200Bevent'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('tool_approval_remove_calendar.create_event')),
    );
    await tester.pump();
    expect(container.read(settingsProvider).alwaysAllowedTools, [
      'calendar.list_calendars',
      'web.images',
    ]);
    // Saved, so it survives a restart.
    expect(
      AppSettings.fromJson(prefs.getString('appSettings')!).alwaysAllowedTools,
      ['calendar.list_calendars', 'web.images'],
    );

    await tester.tap(find.byKey(const ValueKey('tool_approvals_reset')));
    await tester.pump();
    expect(container.read(settingsProvider).alwaysAllowedTools, isEmpty);
    expect(find.byKey(const ValueKey('tool_approvals_empty')), findsOneWidget);
  });

  test('backup and cloud sync keep the list and the newer settings', () {
    final settings = AppSettings(
      alwaysAllowedTools: const ['calendar.list_calendars'],
      webToolsAutoApprove: true,
      thinkingDisplay: 'hidden',
      toolActivity: 'hidden',
    );
    // A local backup stores the settings JSON as is.
    expect(AppSettings.fromJson(settings.toJson()).alwaysAllowedTools, [
      'calendar.list_calendars',
    ]);
    expect(AppSettings.fromMap(const {}).alwaysAllowedTools, isEmpty);

    // A cloud snapshot carrying the keys this fork syncs is accepted.
    final map = settings.toMap();
    final snapshot = CloudSyncSnapshot.fromJson({
      'schema': 1,
      'deviceId': 'device-12345678',
      'revision': 1,
      'updatedAt': DateTime.utc(2026, 11, 30).toIso8601String(),
      'tombstones': <String, dynamic>{},
      'payload': {
        'version': 1,
        'type': 'cloudSync',
        'settings': {
          for (final key in const [
            'alwaysAllowedTools',
            'webToolsAutoApprove',
            'hideThinking',
            'thinkingDisplay',
            'toolActivity',
            'readImagesOnDevice',
            'webSearchEnabled',
            'webSearchProvider',
            'webSearchSearxngUrl',
          ])
            key: map[key],
        },
        'conversations': <Object>[],
        'messages': <Object>[],
        'personas': <Object>[],
        'savedMessages': <Object>[],
        'savedMessageFolders': <Object>[],
        'conversationFolders': <Object>[],
      },
    });
    expect((snapshot.payload['settings'] as Map)['alwaysAllowedTools'], [
      'calendar.list_calendars',
    ]);
  });

  test('speech never starts with stray punctuation', () {
    expect(
      cleanRecognizedSpeech(", what's my morning briefing"),
      "what's my morning briefing",
    );
    expect(cleanRecognizedSpeech('，今天天气'), '今天天气');
    expect(cleanRecognizedSpeech('Hello, world.'), 'Hello, world.');
  });
}
