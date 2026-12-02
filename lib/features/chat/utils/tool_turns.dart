import '../../../core/models/enums.dart';
import '../data/models/message.dart';
import '../data/tools/tool_event.dart';

/// Stop reason of a round that only thought; the app then asked for the
/// final answer in a continuation.
const needsAnswerStopReason = 'needs_answer';

/// Stop reason of the final-answer round after the tool rounds ran out.
const toolLimitStopReason = 'tool_limit';

/// How one assistant message of a tool-using reply is drawn.
class ToolTurnSlot {
  const ToolTurnSlot({
    this.showActionBar = true,
    this.turnToolEvents,
    this.hideOwnToolEvents = false,
    this.chainToolEvents,
  });

  /// False for a tool round that the model continues in a later message:
  /// the actions belong under the final answer only.
  final bool showActionBar;

  /// Every tool event of the reply, across its rounds, on the first message
  /// that has any (where the compact line goes).
  final List<ToolEvent>? turnToolEvents;

  /// True for later rounds, whose events are in [turnToolEvents].
  final bool hideOwnToolEvents;

  /// Every tool event of the reply, on every message of it: what its
  /// pictures and sources come from.
  final List<ToolEvent>? chainToolEvents;
}

/// A reply that used tools is a chain of assistant messages: each tool
/// round's message is followed (after its `tool` results) by a continuation
/// whose `parentMessageId` is that message. Returns a slot for every
/// assistant message in such a chain; other messages get none.
Map<String, ToolTurnSlot> layoutToolTurns(List<Message> timeline) {
  final assistants = [
    for (final message in timeline)
      if (message.role == MessageRole.assistant) message,
  ];
  bool isToolRound(Message m) =>
      (m.toolEvents?.isNotEmpty ?? false) ||
      (m.toolCalls?.isNotEmpty ?? false) ||
      // A round that only thought, followed by the final-answer round.
      m.stopReason == needsAnswerStopReason;
  final continuationOf = <String, Message>{};
  for (final message in assistants) {
    final parent = message.parentMessageId;
    if (parent != null) continuationOf.putIfAbsent(parent, () => message);
  }
  final continued = <String>{
    for (final message in assistants)
      if (isToolRound(message) && continuationOf.containsKey(message.id))
        message.id,
  };
  final isContinuation = <String>{
    for (final id in continued) continuationOf[id]!.id,
  };

  final slots = <String, ToolTurnSlot>{};
  for (final root in assistants) {
    if (isContinuation.contains(root.id)) continue;
    final chain = [root];
    while (continued.contains(chain.last.id)) {
      chain.add(continuationOf[chain.last.id]!);
    }
    final events = [for (final m in chain) ...?m.toolEvents];
    if (chain.length == 1 && events.isEmpty) continue;
    final host = chain.indexWhere((m) => m.toolEvents?.isNotEmpty ?? false);
    for (var i = 0; i < chain.length; i++) {
      slots[chain[i].id] = ToolTurnSlot(
        showActionBar: i == chain.length - 1,
        turnToolEvents: i == host ? events : null,
        hideOwnToolEvents: host >= 0 && i != host,
        chainToolEvents: events,
      );
    }
  }
  return slots;
}
