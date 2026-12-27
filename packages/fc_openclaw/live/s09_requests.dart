import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'support.dart';

/// Answers what an agent and a plugin ask, while another phone looks on. Needs
/// the scripted model of the test setup.
Future<void> main() => live('requests to the user', (lab, checks) async {
  final phone = OpenClawOperator(await lab.owner());
  final onlooker = OpenClawOperator(await lab.owner());
  final key = await phone.sessions.create(label: 'Requests ${newUuid()}');
  final chat = phone.sessions.open(key);
  await nextWhere<ChatLoaded>(chat.updates, (_) => true);

  Future<String> ask(Future<void> Function(QuestionRequest) answer) async {
    final id = newUuid();
    final ended = nextWhere<ChatRunEnded>(
      chat.updates,
      (u) => u.run.runId == id,
    );
    final asked = [
      for (final inbox in [phone.questions, onlooker.questions])
        inbox.changes.firstWhere((list) => list.isNotEmpty),
    ].wait;
    await chat.send(_question, idempotencyKey: id);
    final [[request], [other]] = await asked;
    final question = request.questions.single;
    checks.that(
      'a question',
      request.runId == id &&
          request.sessionKey == key &&
          question.options.map((o) => o.value).join(' ') == 'Red Blue' &&
          question.allowsOther &&
          other.id == request.id,
      question.text,
    );
    final isGone = onlooker.questions.changes.firstWhere((l) => l.isEmpty);
    await answer(request);
    await isGone;
    return (await ended).run.tools.single.output;
  }

  for (final answer in ['Red', 'Something else']) {
    final heard = await ask(
      (request) => phone.questions.answer(request, {
        'color': [answer],
      }),
    );
    checks.that('the answer "$answer"', heard.contains(answer), heard);
  }
  final heard = await ask(phone.questions.dismiss);
  checks.that('no answer', !heard.contains('answered'), heard);

  for (final decision in [ApprovalDecision.allowOnce, ApprovalDecision.deny]) {
    final asked = nextWhere<ApprovalRequest>(
      phone.approvals.changes.expand((waiting) => waiting),
      (r) => r.kind == ApprovalKind.plugin,
    );
    final decided = onlooker.connection.request(
      'plugin.approval.request',
      params: {
        'title': 'Send mail',
        'description': 'To Ann',
        'severity': 'warning',
        'allowedDecisions': ['allow-once', 'deny'],
        'timeoutMs': 60000,
      },
      timeout: const Duration(seconds: 60),
    );
    final request = await asked;
    await phone.approvals.resolve(request, decision);
    final answer = await decided;
    checks.that(
      'a plugin gets "${decision.wire}"',
      request.title == 'Send mail' &&
          request.severity == 'warning' &&
          answer.str('decision') == decision.wire,
      jsonEncode(answer),
    );
  }
  checks.that(
    'nothing waits any more',
    [phone, onlooker].every(
      (o) =>
          o.questions.pending.every((q) => q.sessionKey != key) &&
          o.approvals.pending.every((a) => a.kind != ApprovalKind.plugin),
    ),
  );

  await chat.close();
  await phone.sessions.delete(key);
  for (final operator_ in [phone, onlooker]) {
    await operator_.close();
    await operator_.connection.close();
  }
});

final _question =
    '[[json:ask_user ${jsonEncode({
      'questions': [
        {
          'id': 'color',
          'header': 'Color',
          'question': 'Which color?',
          'options': [
            {'label': 'Red'},
            {'label': 'Blue'},
          ],
        },
      ],
    })}]]';
