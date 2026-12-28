import 'package:fc_client/src/api/agents.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;

/// What became of something that was asked beside a chat.
String describeSide(SideState state) => switch (state) {
  SideWaiting() => 'waiting',
  SideAnswered(:final text) => text,
  SideFailed(:final trouble) =>
    'failed: ${trouble.detail ?? trouble.kind.name}',
  SideLost() => 'lost',
};

/// What somebody sees who watches a chat, and whether that made sense all the
/// time.
final class Viewer {
  Viewer(this.chat) {
    _look(chat.timeline.value);
    final subscription = chat.timeline.changes.listen(_look);
    addTearDown(subscription.cancel);
  }

  final ChatHandle chat;
  int changes = 0;

  /// Every id that was seen, with what it stood for.
  final Map<String, Type> _seen = {};

  /// Every state of the chat, as [said] tells it.
  final Set<String> _states = {};

  List<TimelineItem> get items => chat.timeline.value.items;

  AgentSummary get agent => chat.details.value.agent;

  void _look(Timeline timeline) {
    changes++;
    _states.add(_tell(timeline.items).join('|'));
    final ids = [for (final item in timeline.items) item.id];
    expect(ids.toSet(), hasLength(ids.length), reason: 'ids twice in $ids');
    for (final item in timeline.items) {
      expect(
        _seen.putIfAbsent(item.id, () => item.runtimeType),
        item.runtimeType,
        reason: 'The id ${item.id} means something else now',
      );
    }
  }

  /// The chat in few words, such as `me: Hello` and `agent: Hi`.
  List<String> get said => _tell(items);

  static List<String> _tell(List<TimelineItem> items) => [
    for (final item in items)
      switch (item) {
        UserMessage(:final text, :final send) =>
          'me: $text${send is Sent ? '' : ' (${_stateOf(send)})'}',
        AgentReply(:final text, :final live) =>
          'agent: ${live?.text ?? text}${live == null ? '' : '…'}',
        Work(:final entries, :final isRunning) =>
          'work: ${entries.map(_entry).join(', ')}${isRunning ? '…' : ''}',
        AskItem(:final state) => 'ask: ${state.runtimeType}',
        ChatFailure(:final kind) => 'failure: ${kind.name}',
        ChatNotice(:final kind, :final text) => 'notice: ${kind.name} $text',
        TodoList(:final entries) => 'todos: ${entries.length}',
        SideItem(:final kind, :final ask, :final state) =>
          '${kind.name}: ${ask ?? '-'} > ${describeSide(state)}',
      },
  ];

  static String _stateOf(SendState state) => switch (state) {
    Queued(isHeld: true) => 'held',
    Queued() => 'queued',
    WaitingForMachine() => 'waiting',
    NotSent(:final trouble) => 'not sent: ${trouble.kind.name}',
    Uncertain() => 'uncertain',
    _ => 'sending',
  };

  static String _entry(WorkEntry entry) => switch (entry) {
    ToolStep(:final tool, :final state) => '$tool ${state.name}',
    Interim(:final text) => '"$text"',
    Thought() => 'thought',
    _ => '${entry.runtimeType}',
  };

  Future<void> sees(List<String> expected) async {
    try {
      await until(
        () =>
            said.length == expected.length &&
            said.join('|') == expected.join('|'),
      );
    } on TestFailure {
      expect(said, expected);
    }
  }

  /// Like [sees], for a state that is over again when somebody looks for it.
  Future<void> saw(List<String> expected) async {
    try {
      await until(() => _states.contains(expected.join('|')));
    } on TestFailure {
      expect(_states, contains(expected.join('|')));
    }
  }
}
