import 'package:fc_runtime/fc_runtime.dart';

import '../encode/open_prompt_rows.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/question_desk.dart';
import '../wire/refusals.dart';

/// Answers to what the agent asks. The turn waits for them, so they do not wait
/// for other calls of the session.
void addInteractionMethods(
  MethodTable table, {
  required QuestionDesk Function() questions,
}) {
  const prompt = {
    'session_id': Param.text,
    'execution_generation': Param.whole,
    'prompt_id': Param.text,
  };
  table
    ..add(
      'approval.respond',
      required: {...prompt, 'choice': Param.text},
      optional: {'include': Param.list},
      isOrdered: false,
      handler: (call) {
        final session = call.attachedSession();
        // Only approvals that list several jobs can be answered in part, and
        // the phone asks about one thing at a time.
        if (call.has('include')) throw invalidParams(field: 'include');
        return questions().approve(
          session,
          generation: call.whole('execution_generation'),
          promptId: _promptId(call),
          choice: call.text('choice'),
          by: call.principal,
        );
      },
    )
    ..add(
      'approval.pending',
      family: MethodFamily.shared,
      required: {'session_id': Param.text},
      isOrdered: false,
      handler: (call) => {
        'approvals': [
          for (final prompt in _approvals(call))
            pendingApprovalRow(prompt, call.runtime.say),
        ],
      },
    )
    ..add(
      'approval.received',
      family: MethodFamily.shared,
      required: {'session_id': Param.text, 'request_id': Param.text},
      isOrdered: false,
      handler: (call) => {
        'acknowledged': _approvals(call)
            .any((prompt) => prompt.id == call.text('request_id')),
      },
    )
    ..add(
      'clarify.respond',
      required: {...prompt, 'answer': Param.text},
      isOrdered: false,
      isAnsweredFirst: true,
      handler: (call) => questions().clarify(
        call.attachedSession(),
        generation: call.whole('execution_generation'),
        promptId: _promptId(call),
        answer: call.text('answer'),
        by: call.principal,
      ),
    )
    ..add(
      'clarify.lock',
      required: {'request_id': Param.text, 'question_id': Param.text},
      optional: {'answer': Param.any},
      isOrdered: false,
      isAnsweredFirst: true,
      handler: (call) => questions().lock(
        requestId: call.text('request_id'),
        questionId: call.text('question_id'),
        answer: QuestionDesk.asText(call.params['answer']),
        by: call.principal,
        mayAnswer: call.client.isAttached,
      ),
    )
    ..add(
      'clarify.activity',
      required: {'session_id': Param.text, 'request_id': Param.text},
      isOrdered: false,
      isAnsweredFirst: true,
      handler: (call) => questions().renew(
        call.attachedSession().id,
        call.text('request_id'),
        by: call.principal,
      ),
    );
}

String _promptId(HermesCall call) {
  final id = call.text('prompt_id');
  return id.isEmpty ? throw invalidParams() : id;
}

Iterable<ApprovalPrompt> _approvals(HermesCall call) => call
    .runtime
    .interactions
    .open(sessionId: call.session().id)
    .whereType<ApprovalPrompt>();
