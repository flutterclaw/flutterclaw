import 'package:fc_runtime/fc_runtime.dart';

/// A chat screen reduced to what it shows: one line per message, the tools that
/// run, the text that is being written.
///
/// It is built from a snapshot and changed by events, the way a real client
/// works.
final class ClientView {
  ClientView(SessionSnapshot snapshot)
    : cursor = snapshot.eventCursor,
      title = snapshot.session.title ?? '',
      queue = [for (final a in snapshot.pending) '${a.id} ${a.status.name}'],
      isHeld = snapshot.queueHeld,
      prompts = {for (final prompt in snapshot.prompts) prompt.id} {
    for (final message in snapshot.messages!) {
      _add(message);
    }
    if (snapshot.live case final live?) {
      isRunning = true;
      segment = live.segment;
      text = live.text;
      reasoning = live.reasoning;
      status = live.status;
      tools.addAll([for (final tool in live.tools) tool.callId]);
    }
  }

  int cursor;
  String title;
  final List<String> lines = [];
  List<String> queue;
  bool isHeld;
  final Set<String> prompts;
  final Set<int> _known = {};

  bool isRunning = false;
  int segment = 0;
  String text = '';
  String reasoning = '';
  String status = '';
  final Set<String> tools = {};

  void _add(MessageRecord message) {
    // A hidden piece of an answer can become the reply later on.
    if (message.displayKind == 'hidden') return;
    _known.add(message.id);
    switch (message.role) {
      case 'user' when message.displayKind == null:
        lines.add('user: ${message.text}');
      case 'assistant'
          when message.displayKind == null ||
              message.displayKind == 'redirected':
        if (message.text.isNotEmpty) lines.add('assistant: ${message.text}');
      case 'tool':
        lines.add('tool ${message.toolCallId}: ${message.text}');
    }
  }

  /// Applies an event of this session.
  void apply(RuntimeEvent event) {
    if (event.cursor <= cursor) return;
    cursor = event.cursor;
    switch (event) {
      case SessionStateChanged(:final pending, :final queueHeld):
        queue = [for (final a in pending) '${a.id} ${a.status.name}'];
        isHeld = queueHeld;
        title = event.session.title ?? '';
      case SessionTitled():
        title = event.title;
      case TurnStarted():
        isRunning = true;
        segment = 0;
        text = '';
        reasoning = '';
        status = '';
        tools.clear();
        if (!event.isHidden && _known.add(event.userMessageId!)) {
          lines.add('user: ${event.text}');
        }
      case TextStreamed():
        if (event.segment > segment && text.isEmpty) segment = event.segment;
        if (event.segment != segment || event.offset != text.length) {
          throw StateError(
            'Text does not fit: $segment/${text.length} got '
            '${event.segment}/${event.offset}',
          );
        }
        text += event.text;
      case ReasoningStreamed():
        reasoning += event.text;
      case SegmentSealed():
        if (event.text.isNotEmpty) lines.add('assistant: ${event.text}');
        segment = event.segment + 1;
        text = '';
        reasoning = '';
      case TurnStatusChanged():
        status = event.text;
      case ToolStarted():
        tools.add(event.callId);
      case ToolCompleted():
        tools.remove(event.callId);
        if (_known.add(event.messageId!)) {
          lines.add('tool ${event.callId}: ${event.result.text}');
        }
      case PromptOpened():
        prompts.add(event.prompt.id);
      case PromptSettled():
        prompts.remove(event.prompt.id);
      case TurnCompleted():
        isRunning = false;
        if (event.replyMessageId case final id?
            when _known.add(id) &&
                event.text.isNotEmpty &&
                !event.repeatsSegment) {
          lines.add('assistant: ${event.text}');
        }
        text = '';
        reasoning = '';
        status = '';
        tools.clear();
      default:
    }
  }

  @override
  String toString() => [
    ...lines,
    if (isRunning) 'live $segment: "$text" "$reasoning" "$status" $tools',
    'queue $queue ${isHeld ? 'held' : ''}, prompts $prompts, "$title"',
  ].join('\n');
}
