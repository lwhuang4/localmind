import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/core/theme/app_theme.dart';
import 'package:localmind/features/chat/providers/chat_providers.dart';
import 'package:localmind/features/chat/views/components/chat_bottom_bar.dart';
import 'package:localmind/features/chat/views/components/chat_input_bar.dart';
import 'package:localmind/features/servers/data/models/server.dart';
import 'package:localmind/features/servers/providers/server_providers.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';
import 'package:localmind/core/utils/system_insets.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The chat layout the app uses: a resizing Scaffold whose body is a Stack
/// with the message area and the bottom bar pinned to its bottom.
class _ChatLayout extends StatelessWidget {
  const _ChatLayout();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        const SizedBox(height: 56, child: Placeholder()),
        Expanded(
          child: Stack(
            children: [
              const Positioned.fill(child: ColoredBox(color: Colors.white)),
              ChatBottomBar(
                isStreaming: false,
                keyboardBottomInset: bottomKeyboardInset(context),
                inputFocusNode: FocusNode(),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

void main() {
  testWidgets('the input bar returns to the bottom when the keyboard closes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(bottom: 48 * 3);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48 * 3);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          chatProvider.overrideWith(_StubChatNotifier.new),
          activeServerProvider.overrideWith(_StubActiveServerNotifier.new),
          serversProvider.overrideWith(_StubServersNotifier.new),
          ttsProvider.overrideWith(_StubTtsNotifier.new),
        ],
        child: ShadTheme(
          data: AppTheme.lightShadTheme,
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: _ChatLayout(),
          ),
        ),
      ),
    );
    await tester.pump();

    double barBottom() => tester.getBottomLeft(find.byType(ChatBottomBar)).dy;
    final screenHeight = 2340 / 3;
    expect(barBottom(), closeTo(screenHeight, 0.5));

    // Keyboard open: the bar rides on top of it.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    await tester.pump();
    expect(barBottom(), closeTo(screenHeight - 300, 0.5));

    // Keyboard closed: back at the bottom, no empty band below.
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    expect(barBottom(), closeTo(screenHeight, 0.5));
    expect(find.byType(ChatInputBar), findsOneWidget);
    expect(
      tester.getBottomLeft(find.byType(ChatInputBar)).dy,
      greaterThan(screenHeight - 48 - 80),
    );
  });
}

class _StubChatNotifier extends ChatNotifier {
  @override
  ChatState build() => const ChatState();
}

class _StubActiveServerNotifier extends ActiveServerNotifier {
  @override
  Server? build() => null;
}

class _StubServersNotifier extends ServersNotifier {
  @override
  Future<List<Server>> build() async => const [];
}

class _StubTtsNotifier extends TtsNotifier {
  @override
  TtsState build() => const TtsState();
}
