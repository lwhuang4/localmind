import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/app_providers.dart';
import '../../../../core/services/screen_keep_awake.dart';

/// Keeps the screen on while a chat is on screen (PerfTrack 2.8 keepOn,
/// dictation.js 1242-1272), while 'Keep the screen on in chat' is on. It's
/// taken when the chat is shown and released when it leaves or the app
/// goes to the background, and taken again when the user comes back.
class ChatScreenKeepAwake extends ConsumerStatefulWidget {
  const ChatScreenKeepAwake({super.key});

  @override
  ConsumerState<ChatScreenKeepAwake> createState() =>
      _ChatScreenKeepAwakeState();
}

class _ChatScreenKeepAwakeState extends ConsumerState<ChatScreenKeepAwake>
    with WidgetsBindingObserver {
  static const _holder = 'chat';
  bool _foreground = true;
  // Held from initState: Riverpod's ref is gone by dispose().
  late final ScreenKeepAwake _keep;

  @override
  void initState() {
    super.initState();
    _keep = ref.read(screenKeepAwakeProvider);
    WidgetsBinding.instance.addObserver(this);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasForeground = _foreground;
    _foreground =
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.detached;
    if (wasForeground != _foreground) _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_keep.release(_holder));
    super.dispose();
  }

  void _sync() {
    final wanted = ref.read(settingsProvider).keepScreenOnInChat;
    if (wanted && _foreground) {
      unawaited(_keep.acquire(_holder));
    } else {
      unawaited(_keep.release(_holder));
    }
  }

  @override
  Widget build(BuildContext context) {
    // The setting can flip while the chat stays on screen.
    ref.listen(
      settingsProvider.select((s) => s.keepScreenOnInChat),
      (_, _) => _sync(),
    );
    return const SizedBox.shrink();
  }
}
