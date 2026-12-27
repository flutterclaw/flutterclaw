import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/session_snapshot.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import 'session_finder.dart';

/// Opening and leaving sessions, and reading what a client missed.
void addSessionOpenMethods(MethodTable table) {
  table
    ..add(
      'session.resume',
      optional: {
        'session_id': Param.text,
        'title': Param.text,
        'latest': Param.text,
        'workspace': Param.text,
        'source': Param.text,
        'editor': Param.object,
        'api_key': Param.text,
        'defer_history': Param.flag,
        'omit_messages': Param.flag,
        'cols': Param.whole,
        'display_projection': Param.flag,
      },
      handler: _resume,
    )
    ..add(
      'session.detach',
      required: {'session_id': Param.text, 'subscription_id': Param.text},
      optional: {'end_reason': Param.text, 'reset_to_session_id': Param.text},
      handler: _detach,
    )
    ..add(
      'session.events.since',
      required: {'session_id': Param.text},
      optional: {
        'last_sequence': Param.any,
        'last_seen': Param.any,
        'replay_epoch': Param.any,
        'max_bytes': Param.any,
      },
      handler: _eventsSince,
    );
}

/// How many of the latest messages a client gets at once. It reads older ones
/// page by page.
const int _maxMessages = 1000;

JsonMap _resume(HermesCall call) {
  // The phone has neither editors that lend their tools nor keys for one run.
  for (final name in const ['editor', 'api_key']) {
    if (call.has(name)) throw refusal('unsupported_control', field: name);
  }
  return openSession(
    call,
    _resumed(call),
    omitMessages: call.flag('omit_messages'),
    withDisplayRows: call.flag('display_projection'),
  );
}

String _resumed(HermesCall call) {
  if (call.optText('latest') case final family?) {
    if (!const {'cli', 'tui'}.contains(family)) throw invalidParams();
    return latestSession(call.runtime, call.agent, family) ??
        (throw notFound());
  }
  if (call.optText('title') case final title?) {
    if (title.trim().isEmpty) throw invalidParams();
    return titledSession(call.runtime, call.agent, title) ?? (throw notFound());
  }
  if (!call.has('session_id')) throw notFound();
  return call.session().id;
}

/// Attaches the client to a session and describes its state, in one step: the
/// first event the client gets is the one after this state.
JsonMap openSession(
  HermesCall call,
  String sessionId, {
  bool omitMessages = false,
  bool withDisplayRows = false,
}) {
  final open = call.client.sessions;
  final snapshot = call.runtime.sessions.snapshot(
    sessionId,
    messageLimit: omitMessages ? 0 : _maxMessages,
  );
  final subscription = open.open(snapshot);
  call.afterAnswer(subscription.begin);
  final feed = subscription.feed;
  return sessionSnapshot(
    call.runtime,
    snapshot,
    position: (
      replayEpoch: feed.epoch,
      lastSequence: feed.lastSequence,
      subscriptionId: subscription.id,
    ),
    prompts: open.questionRows(sessionId),
    openRequests: open.questionRequests(sessionId),
    todoRevision: snapshot.todos.isEmpty ? 0 : _newestMessage(call, snapshot),
    withDisplayRows: withDisplayRows,
  );
}

/// The to-do list is as new as the latest message at least. Its later versions
/// carry the id of a later one.
int _newestMessage(HermesCall call, SessionSnapshot snapshot) =>
    (snapshot.messages ??
            call.runtime.sessions
                .messages(snapshot.session.id, const MessageQuery(limit: 1))
                .messages)
        .lastOrNull
        ?.id ??
    0;

final RegExp _endReason = RegExp(r'^[a-z][a-z_]{0,31}$');

/// Leaving is all it does: a session of the phone never ends because a window
/// was closed.
JsonMap _detach(HermesCall call) {
  final sessionId = call.text('session_id');
  final subscriptionId = call.text('subscription_id');
  final endReason = call.optText('end_reason');
  final successor = call.optText('reset_to_session_id');
  if (sessionId.isEmpty ||
      subscriptionId.isEmpty ||
      (endReason != null && !_endReason.hasMatch(endReason)) ||
      (successor != null &&
          (endReason == null ||
              successor == sessionId ||
              !call.client.isAttached(successor)))) {
    throw invalidParams();
  }
  return {
    'session_id': sessionId,
    'subscription_id': subscriptionId,
    'detached': call.client.sessions.close(
      sessionId,
      subscriptionId: subscriptionId,
    ),
  };
}

JsonMap _eventsSince(HermesCall call) {
  final sequence =
      call.params['last_sequence'] ?? call.params['last_seen'] ?? 0;
  final epoch = call.params['replay_epoch'];
  final maxBytes = call.params['max_bytes'];
  if (sequence is! int ||
      sequence < 0 ||
      epoch is! String? ||
      maxBytes is! int? ||
      (maxBytes != null && maxBytes < 0)) {
    throw invalidParams();
  }
  final id = call.text('session_id');
  if (call.runtime.sessions.find(id) == null) throw notFound();
  return call.client.sessions.since(
    id,
    sequence,
    epoch: epoch,
    maxBytes: maxBytes,
  );
}
