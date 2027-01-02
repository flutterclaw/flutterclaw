import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/message_rows.dart';
import '../encode/names.dart';
import '../encode/session_export.dart';
import '../encode/session_info.dart';
import '../encode/usage.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import 'session_transcript.dart';

/// Reading one session without opening it.
void addSessionReadMethods(MethodTable table) {
  table
    ..add(
      'session.info',
      required: {'session_id': Param.text},
      handler: (call) =>
          sessionSettings(call.runtime, call.session(), isComplete: true),
    )
    ..add(
      'session.stats',
      required: {'session_id': Param.text},
      handler: _stats,
    )
    ..add(
      'session.history',
      family: MethodFamily.shared,
      required: {'session_id': Param.text},
      handler: (call) {
        final rows = displayRows(
          allMessages(call.runtime, call.session().id),
          providers: call.runtime.models.providers,
          say: call.runtime.say,
        );
        return {'count': rows.length, 'messages': rows};
      },
    )
    ..add(
      'session.export',
      required: {'session_id': Param.text},
      optional: {'format': Param.text, 'redact': Param.flag},
      handler: _export,
    )
    ..add(
      'session.control.read',
      family: MethodFamily.shared,
      required: {'session_id': Param.text},
      // Clients ask it when they open a chat, also while a summary is written.
      isOrdered: false,
      handler: (call) {
        call.session();
        // Goals, loops and heartbeats are not part of the phone's agent.
        return const {
          'control': {
            'goal': null,
            'loop': null,
            'heartbeat': null,
            'revision': '',
            'updated_at': 0,
          },
        };
      },
    );
  addTranscriptMethod(table);
}

/// Every message of a session, oldest first, read in portions.
/// [includeCompacted]: also those that a summary has replaced for the model.
Iterable<MessageRecord> allMessages(
  ClawRuntime runtime,
  String sessionId, {
  bool includeCompacted = false,
}) sync* {
  int? after;
  while (true) {
    final page = runtime.sessions.messages(
      sessionId,
      MessageQuery(
        limit: 500,
        afterId: after,
        newestFirstPage: false,
        includeCompacted: includeCompacted,
      ),
    );
    yield* page.messages;
    if (!page.hasMore || page.messages.isEmpty) return;
    after = page.messages.last.id;
  }
}

JsonMap _stats(HermesCall call) {
  final session = call.session();
  final runtime = call.runtime;
  final model = modelOfSession(runtime, session);
  final window = model == null ? 0 : runtime.models.info(model).contextWindow;
  int total({required bool includeCompacted}) => runtime.sessions
      .messages(
        session.id,
        MessageQuery(limit: 1, includeCompacted: includeCompacted),
      )
      .total;
  final wasCompacted =
      total(includeCompacted: true) != total(includeCompacted: false);
  return {
    ...usagePayload(
      usage: session.usage,
      model: model,
      contextTokens: session.contextTokens,
      contextWindow: window,
    )..remove('usage'),
    'model': model?.model ?? '',
    'provider': model?.provider ?? '',
    'context_length': window == 0 ? null : window,
    'config_context_length': null,
    // The runtime does not count them, only whether there was one.
    'compression_count': wasCompacted ? 1 : 0,
    'avg_latency_s': null,
    'tokens_per_s': null,
    'last_turn_tokens': 0,
    'rate_limit': null,
    'active_subagents': _workingSubagents(runtime, session.id),
    'fallback_model': null,
  };
}

int _workingSubagents(ClawRuntime runtime, String sessionId) => runtime
    .sessions
    .active
    .where((session) => session.parentId == sessionId)
    .where((session) => session.source == SessionSource.subagent)
    .length;

JsonMap _export(HermesCall call) {
  final session = call.session();
  final format = switch ((call.optText('format') ?? '').trim().toLowerCase()) {
    '' || 'json' => 'json',
    'md' || 'markdown' => 'md',
    'html' => throw refusal('unsupported_control', field: 'format'),
    _ => throw invalidParams(),
  };
  final runtime = call.runtime;
  final messages = allMessages(runtime, session.id, includeCompacted: true);
  final model = modelOfSession(runtime, session);
  return exportResult(
    sessionId: session.id,
    format: format,
    redact: call.flag('redact'),
    content: format == 'json'
        ? sessionJson(runtime, session, messages)
        : sessionMarkdown(session, messages, model: model?.model),
  );
}
