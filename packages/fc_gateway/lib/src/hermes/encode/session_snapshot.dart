import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'admission_rows.dart';
import 'message_rows.dart';
import 'names.dart';
import 'session_info.dart';

/// Where a subscription starts in the events of a session.
typedef StreamPosition = ({
  String replayEpoch,
  int lastSequence,
  String subscriptionId,
});

/// The answer to `session.resume` and `session.create`: everything a client
/// needs to show the session, consistent with [position].
///
/// [prompts] are the open questions in the form this client can answer, and
/// [openRequests] the server requests it has to answer.
JsonMap sessionSnapshot(
  ClawRuntime runtime,
  SessionSnapshot snapshot, {
  required StreamPosition position,
  required List<JsonMap> prompts,
  List<JsonMap> openRequests = const [],
  int todoRevision = 0,
  bool withDisplayRows = false,
}) {
  final session = snapshot.session;
  final profile = session.agentId;
  final messages = snapshot.messages;
  final providers = runtime.models.providers;
  return {
    'session_id': session.id,
    'stored_session_id': session.id,
    'messages': [
      for (final message in messages ?? const <MessageRecord>[])
        messageRow(message, providers: providers, say: runtime.say),
    ],
    if (messages == null) 'messages_omitted': true,
    if (withDisplayRows && messages != null)
      'display_messages': displayRows(
        messages,
        providers: providers,
        say: runtime.say,
      ),
    'message_count': session.messageCount,
    'todo_state': snapshot.todos.isEmpty
        ? null
        : {
            'todos': [for (final todo in snapshot.todos) todoRow(todo)],
            'revision': todoRevision,
          },
    'running': session.isRunning,
    'turn_started_at': epochOrNull(session.turnStartedAt),
    // Nobody repeats the line of a wait, which can last for hours.
    'wait_notice': switch (snapshot.live?.waitNotice) {
      null || '' => null,
      final notice => notice,
    },
    // Ours: the turn that runs, as the rows name it.
    'turn_id': ?snapshot.live?.turnId,
    'authority_epoch': runtime.identity.authorityEpoch,
    'replay_epoch': position.replayEpoch,
    'last_sequence': position.lastSequence,
    'subscription_id': position.subscriptionId,
    'revision': session.revision,
    'execution_generation': session.generation,
    'pending': [
      for (final admission in snapshot.pending)
        pendingRow(admission, profile: profile),
    ],
    'queue_held': snapshot.queueHeld,
    'prompts': prompts,
    'info': sessionSettings(runtime, session, isComplete: true),
    'open_requests': openRequests,
  };
}

/// An item of the agent's to-do list.
JsonMap todoRow(TodoItem todo) => {
  'id': todo.id,
  'content': todo.text,
  'status': todo.status,
};
