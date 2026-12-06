import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/tts_providers.dart';

/// Whether the user scrolled away while a reply is being read aloud
/// (PerfTrack's follow.user — only hand scrolls stop the following).
class ReadingFollowState {
  const ReadingFollowState({this.userPaused = false});

  final bool userPaused;

  ReadingFollowState copyWith({bool? userPaused}) =>
      ReadingFollowState(userPaused: userPaused ?? this.userPaused);
}

class ReadingFollowNotifier extends Notifier<ReadingFollowState> {
  @override
  ReadingFollowState build() => const ReadingFollowState();

  /// From the chat screen: a real touch on the message list while a reply
  /// is being read suspends the follow and shows the chip (PerfTrack stops
  /// following on touch/wheel input only, never on its own scrolls).
  void userTouched() {
    final tts = ref.read(ttsProvider);
    if (!tts.isSpeaking || tts.playingMessageId == null || tts.isPreview) {
      return;
    }
    if (!state.userPaused) {
      state = state.copyWith(userPaused: true);
    }
  }

  /// The 'Follow reading' chip: keep the current sentence in view again.
  void resume() {
    if (state.userPaused) state = state.copyWith(userPaused: false);
  }

  /// A finished or stopped reading starts the next one following.
  void reset() {
    if (state.userPaused) state = state.copyWith(userPaused: false);
  }
}

final readingFollowProvider =
    NotifierProvider<ReadingFollowNotifier, ReadingFollowState>(
      ReadingFollowNotifier.new,
    );
