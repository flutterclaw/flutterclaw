import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../api/api_turn.dart';
import '../../api/turn_result.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import 'prompt_input.dart';

/// `/background` and `/btw` of the clients: work beside a conversation. The
/// answer names the task at once, and the result comes as an event of the
/// conversation it was asked in. As with Hermes, the name of a task in the
/// background is the id of the chat it has.
void addSideTaskMethods(MethodTable table) {
  const params = {'session_id': Param.text, 'text': Param.text};
  const files = {'attachments': Param.list};
  table
    ..add(
      'prompt.background',
      family: MethodFamily.shared,
      required: params,
      optional: files,
      handler: _background,
    )
    ..add(
      'prompt.btw',
      family: MethodFamily.shared,
      required: params,
      optional: files,
      handler: _aside,
    );
}

/// A task in a chat of its own, which stays in the list: there the user sees
/// what was done and answers what the agent asks.
Future<JsonMap> _background(HermesCall call) async {
  final (session, text, files) = await _asked(call);
  return _start(
    call,
    NewSession(
      requestId: newUuidHex(),
      agentId: session.agentId,
      source: SessionSource.ofChatBeside(session.source),
      title: _title(text),
      model: session.model,
      effort: session.effort,
      workspace: session.workspace,
      projectId: session.projectId,
    ),
    (id, submissionId) => PromptSubmission(
      sessionId: id,
      submissionId: submissionId,
      text: text,
      attachments: files,
    ),
    (task, answer) => _report(call, session.id, 'background.complete', {
      'task_id': task,
      'text': answer,
    }),
  );
}

/// A question about the conversation, answered from what was said so far. It
/// leaves no trace, and the agent has no tools for it, so it changes nothing.
Future<JsonMap> _aside(HermesCall call) async {
  final (session, text, files) = await _asked(call);
  final said = _saidIn(call.runtime, session.id);
  return _start(
    call,
    NewSession(
      requestId: newUuidHex(),
      agentId: session.agentId,
      source: SessionSource.tool,
      title: _title(text),
      model: session.model,
      effort: session.effort,
      isHidden: true,
      isTemporary: true,
      toolsets: const [],
    ),
    (id, submissionId) => PromptSubmission(
      sessionId: id,
      submissionId: submissionId,
      text: text,
      context: '$_asideRules\n\n<conversation>\n$said\n</conversation>',
      attachments: files,
    ),
    (task, answer) => _report(call, session.id, 'btw.complete', {
      'task_id': task,
      'question': text,
      'text': answer,
    }),
    isKept: false,
  );
}

const String _asideRules =
    'The user asks a quick question beside a conversation with you that goes '
    'on. What was said in it so far is below. Answer only the question, '
    'briefly, and do not go on with the work of the conversation. You have no '
    'tools for this. If the conversation does not say it, tell the user so.';

/// The conversation, and what is asked beside it with which files.
Future<(SessionRecord, String, List<Attachment>)> _asked(
  HermesCall call,
) async {
  final session = call.attachedSession();
  final asked = call.text('text').trim();
  if (asked.isEmpty) throw invalidParams(field: 'text');
  final named = call.has('attachments')
      ? await namedFiles(call)
      : const <Attachment>[];
  final (:text, :files) = await withoutFiles(call.runtime.media, asked);
  return (session, text, together(named, files));
}

String _title(String text) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ');
  return line.length <= 60 ? line : '${line.substring(0, 59).trimRight()}…';
}

typedef _Prompt = PromptSubmission Function(
  String sessionId,
  String submissionId,
);

Future<JsonMap> _start(
  HermesCall call,
  NewSession wanted,
  _Prompt prompt,
  void Function(String task, String answer) report, {
  bool isKept = true,
}) async {
  final runtime = call.runtime;
  final session = await runtime.sessions.create(wanted, by: call.principal);
  final task = isKept ? session.id : 'btw_${randomHex(3)}';
  final turn = ApiTurn(runtime, session.id);
  try {
    turn.attach(
      await runtime.prompts.submit(
        prompt(session.id, task),
        by: call.principal,
      ),
    );
  } on Object {
    turn.dispose();
    rethrow;
  }
  call.afterAnswer(
    () => unawaited(
      turn.result.then((result) async {
        report(task, _answer(runtime, session.id, result));
        if (!isKept) await _forget(runtime, session.id, call.principal);
      }),
    ),
  );
  return {'task_id': task};
}

String _answer(ClawRuntime runtime, String sessionId, TurnResult result) {
  final say = runtime.say;
  final last = runtime.sessions
      .messages(sessionId, const MessageQuery(limit: 1))
      .messages
      .lastOrNull;
  return switch (result.outcome) {
    TurnOutcome.completed when result.text.isNotEmpty => result.text,
    TurnOutcome.completed => say('It is done. There was no answer.'),
    TurnOutcome.failed when last?.displayKind == 'failed_turn' =>
      'error: ${last!.displayText ?? last.text}',
    _ => say('It was stopped before it was done.'),
  };
}

void _report(HermesCall call, String sessionId, String type, JsonMap payload) =>
    call.client.sessions.publish(sessionId, type, payload);

Future<void> _forget(ClawRuntime runtime, String id, Principal by) async {
  final session = runtime.sessions.find(id);
  if (session == null) return;
  try {
    await runtime.sessions.mutate(
      SessionMutation(
        sessionId: id,
        requestId: newUuidHex(),
        change: const DeleteSession(),
        expectedRevision: session.revision,
        expectedGeneration: session.generation,
      ),
      by: by,
    );
  } on RuntimeRefusal {
    // Hidden as it is, it does no harm.
  }
}

const int _maxSaid = 24000;
const int _maxMessage = 4000;

/// The end of the conversation as plain text.
String _saidIn(ClawRuntime runtime, String sessionId) {
  final lines = <String>[];
  var room = _maxSaid;
  final messages = runtime.sessions
      .messages(sessionId, const MessageQuery(limit: 60))
      .messages;
  for (final message in messages.reversed) {
    final text = message.text.trim();
    if (text.isEmpty || !const {'user', 'assistant'}.contains(message.role)) {
      continue;
    }
    final line =
        '${message.role}: '
        '${text.length > _maxMessage ? text.substring(0, _maxMessage) : text}';
    room -= line.length;
    if (room < 0) break;
    lines.add(line);
  }
  return lines.isEmpty ? '(nothing yet)' : lines.reversed.join('\n\n');
}
