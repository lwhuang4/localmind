import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// How the chat follows a reply as it streams (like PerfTrack's chat, with
/// the thinking kept in view):
///
/// - A reply that starts while you're at the bottom (or right after you
///   send) is followed.
/// - While the model thinks (the live thinking box, tool steps, a later
///   round's thinking) the view keeps to the bottom, so the activity stays
///   in view.
/// - Once answer text streams, it follows only while the answer still fits:
///   until the answer's top is [pinMargin] below the top of the chat. From
///   then on nothing moves by itself, and [newTextBelow] turns on while
///   something arrives below ("↓ New text").
/// - A later round that thinks again (after a tool call, or the final-answer
///   round) is followed again until its answer starts.
/// - It never scrolls up on its own and never fights you: any drag or fling
///   of yours stops the following at once, for the rest of the reply.
/// - [jumpToEnd] (the button) goes to the end; the next reply is followed
///   again from there.
class ChatAutoScrollController {
  ChatAutoScrollController();

  /// How far below the top of the chat a long reply's top stops.
  static const pinMargin = 48.0;

  /// Within this distance of the end counts as "at the bottom".
  static const atEndSlack = 24.0;

  /// A reply starting within this distance of the end is pinned.
  static const pinSlack = 120.0;

  /// Something new arrived below what is on screen.
  final ValueNotifier<bool> newTextBelow = ValueNotifier(false);

  /// Put on the streaming reply's answer text; the pin is measured from it.
  final GlobalKey answerKey = GlobalKey(debugLabel: 'streaming answer');

  ScrollController? _controller;
  bool _pinned = false;
  bool _streaming = false;

  /// You scrolled during this reply: nothing follows until the next one.
  bool _userStopped = false;

  /// Answer text is streaming (else the model is thinking or using tools).
  bool _answering = false;
  String? _streamingId;
  double? _answerTop;
  bool _followScheduled = false;
  String? _lastUserMessageId;
  String? _lastConversationId;

  bool get pinned => _pinned;

  void attach(ScrollController controller) => _controller = controller;

  void dispose() => newTextBelow.dispose();

  double? get _distanceToEnd {
    final c = _controller;
    if (c == null || !c.hasClients) return null;
    final p = c.position;
    return p.maxScrollExtent - p.pixels;
  }

  /// From the list's [ScrollNotification]s (only the list itself, not the
  /// sideways scrolling code blocks inside it).
  bool handleNotification(Notification notification) {
    if (notification is ScrollNotification && notification.depth != 0) {
      return false;
    }
    if (notification is UserScrollNotification) {
      if (notification.direction != ScrollDirection.idle) {
        _pinned = false;
        _userStopped = true;
      }
    } else if (notification is ScrollMetricsNotification) {
      if (notification.depth == 0) _contentChanged();
    } else if (notification is ScrollUpdateNotification ||
        notification is ScrollEndNotification) {
      _updateBelow();
    }
    return false;
  }

  void _contentChanged() {
    if (_pinned) {
      _scheduleFollow();
    } else {
      _updateBelow();
    }
  }

  /// At the end: nothing below. Away from it while a reply that isn't
  /// followed streams: it arrives below (a reply far below isn't even laid
  /// out, so its growth can't be measured).
  void _updateBelow() {
    final distance = _distanceToEnd ?? 0;
    if (distance <= atEndSlack) {
      _setBelow(false);
    } else if (_streaming && !_pinned) {
      _setBelow(true);
    }
  }

  /// Called on every build of the chat with the current conversation state.
  void update({
    required String? conversationId,
    required String? lastUserMessageId,
    required bool isStreaming,
    String? streamingMessageId,
    bool hasAnswerText = false,
  }) {
    // A new chat gets its id once your first message is sent, while its
    // reply streams: that isn't opening another chat.
    final opened =
        conversationId != _lastConversationId &&
        !(isStreaming && _lastConversationId == null);
    final sent =
        !opened &&
        lastUserMessageId != null &&
        lastUserMessageId != _lastUserMessageId;
    final started = isStreaming && !_streaming;
    final ended = !isStreaming && _streaming;
    // A new round (tool follow-up, final-answer round) or text that starts
    // or restarts: the phase changes.
    final newRound =
        isStreaming &&
        streamingMessageId != null &&
        streamingMessageId != _streamingId;
    final answerStarted = isStreaming && hasAnswerText && !_answering;
    final thinkingAgain = isStreaming && !hasAnswerText && _answering;
    _lastConversationId = conversationId;
    _lastUserMessageId = lastUserMessageId;
    _streaming = isStreaming;
    if (isStreaming) _streamingId = streamingMessageId;
    _answering = isStreaming && hasAnswerText;

    if (opened) {
      _pinned = false;
      _userStopped = false;
      _answerTop = null;
      _setBelow(false);
      _afterLayout(
        () => _controller?.jumpTo(_controller!.position.maxScrollExtent),
      );
      return;
    }
    if (sent) {
      // Your own message: show it, and follow the reply that follows.
      _pinned = true;
      _userStopped = false;
      _answerTop = null;
      _setBelow(false);
      _afterLayout(_toEnd);
      return;
    }
    if (started) {
      _answerTop = null;
      _pinned = _pinned || (_distanceToEnd ?? 0) <= pinSlack;
      // A reply that starts while you read above is left alone.
      _userStopped = !_pinned;
    }
    if (newRound || thinkingAgain) {
      // Thinking again: follow the activity unless you scrolled.
      _answerTop = null;
      if (!_userStopped) _pinned = true;
    }
    if (answerStarted) _answerTop = null;
    if (_pinned && (started || newRound || thinkingAgain || answerStarted)) {
      _scheduleFollow();
    } else if (started) {
      _updateBelow();
    }
    if (ended) {
      if (_pinned) _scheduleFollow();
      _pinned = false;
      _answering = false;
    }
  }

  /// Notifier changes wait for the frame when it is being built.
  void _setBelow(bool value) {
    if (newTextBelow.value == value) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => newTextBelow.value = value,
      );
    } else {
      newTextBelow.value = value;
    }
  }

  /// The "↓ New text" button: to the end; while the model is still
  /// thinking, keep following.
  void jumpToEnd() {
    _setBelow(false);
    _userStopped = false;
    if (_streaming && !_answering) _pinned = true;
    _toEnd();
  }

  void _toEnd() {
    final c = _controller;
    if (c == null || !c.hasClients) return;
    c.animateTo(
      c.position.maxScrollExtent,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  void _scheduleFollow() {
    if (_followScheduled) return;
    _followScheduled = true;
    _afterLayout(() {
      _followScheduled = false;
      _follow();
    });
  }

  /// Thinking: down to the end. Answering: down to the end, but no further
  /// than the answer's top at [pinMargin].
  void _follow() {
    final c = _controller;
    if (!_pinned || c == null || !c.hasClients) return;
    final p = c.position;
    var target = p.maxScrollExtent;
    if (_answering) {
      _answerTop ??= _measureAnswerTop();
      final top = _answerTop;
      if (top != null && top - pinMargin < target) target = top - pinMargin;
    }
    if (target > p.pixels + 0.5) {
      c.jumpTo(target);
    } else if (target < p.maxScrollExtent - atEndSlack) {
      // The answer no longer fits: stop following; the rest goes below.
      _pinned = false;
      _setBelow(true);
    }
  }

  /// Where the streaming answer text starts in the list.
  double? _measureAnswerTop() {
    final object = answerKey.currentContext?.findRenderObject();
    if (object is! RenderBox || !object.hasSize || !object.attached) {
      return null;
    }
    final viewport = RenderAbstractViewport.maybeOf(object);
    if (viewport == null) return null;
    return viewport.getOffsetToReveal(object, 0).offset;
  }

  void _afterLayout(VoidCallback action) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        final c = _controller;
        if (c != null && c.hasClients) action();
      })
      // A post-frame callback alone waits for some later frame.
      ..ensureVisualUpdate();
  }
}

/// Space between the input bar's top edge and the "↓ New text" button.
const newTextButtonGap = 78.0;

/// "↓ New text": shows while something arrives below what is on screen;
/// a tap goes to the end.
class NewTextBelowButton extends StatelessWidget {
  const NewTextBelowButton({
    super.key,
    required this.autoScroll,
    required this.bottom,
  });

  final ChatAutoScrollController autoScroll;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      left: 0,
      right: 0,
      bottom: bottom,
      child: ValueListenableBuilder<bool>(
        valueListenable: autoScroll.newTextBelow,
        builder: (context, show, _) => IgnorePointer(
          ignoring: !show,
          child: AnimatedOpacity(
            opacity: show ? 1 : 0,
            duration: const Duration(milliseconds: 150),
            child: Center(
              child: Material(
                key: const ValueKey('new_text_below'),
                color: scheme.inverseSurface,
                elevation: 3,
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: autoScroll.jumpToEnd,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Text(
                      '↓ New text',
                      style: TextStyle(
                        color: scheme.onInverseSurface,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
