import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/services/screen_keep_awake.dart';
import 'package:localmind/features/chat/views/components/chat_screen_keep_awake.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';

class _Settings extends SettingsNotifier {
  _Settings(this._initial);
  final AppSettings _initial;
  @override
  AppSettings build() => _initial;
  void set(AppSettings s) => state = s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<bool> calls;
  late _Settings settings;
  late ProviderContainer container;

  Widget host({bool on = true}) {
    calls = [];
    final keep = ScreenKeepAwake(apply: (v) async => calls.add(v));
    settings = _Settings(AppSettings(keepScreenOnInChat: on));
    container = ProviderContainer(
      overrides: [
        screenKeepAwakeProvider.overrideWithValue(keep),
        settingsProvider.overrideWith(() => settings),
      ],
    );
    return UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ChatScreenKeepAwake())),
    );
  }

  Future<void> leaveChat(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      ),
    );
    await tester.pump();
  }

  testWidgets('the screen is held on while the chat is shown, released '
      'when it leaves', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();
    expect(calls, [true]);

    await leaveChat(tester);
    expect(calls, [true, false]);
  });

  testWidgets('background releases it; returning takes it again', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.pump();
    expect(calls, [true]);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(calls, [true, false]);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls, [true, false, true]);
  });

  testWidgets('off by default: nothing is asked for, flipping on holds it', (
    tester,
  ) async {
    await tester.pumpWidget(host(on: false));
    await tester.pump();
    expect(calls, isEmpty);

    settings.set(AppSettings(keepScreenOnInChat: true));
    await tester.pump();
    expect(calls, [true]);
  });

  testWidgets('backgrounded and switched off: nothing on resume', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    settings.set(AppSettings(keepScreenOnInChat: false));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls, [true, false]); // only the first hold and its release
  });
}
