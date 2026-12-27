import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'support.dart';

/// Chats with plain text, reasoning, a tool that needs approval, and an abort.
/// Needs the scripted model of the test setup.
Future<void> main() => live('chat', (lab, checks) async {
  final connection = await lab.owner();
  final operator_ = OpenClawOperator(connection);
  final key = await operator_.sessions.create(label: 'Chat ${newUuid()}');
  final chat = operator_.sessions.open(key);
  final updates = <ChatUpdate>[];
  chat.updates.listen(updates.add);
  await nextWhere<ChatLoaded>(chat.updates, (_) => true);

  Future<RunState> ask(String text) async {
    updates.clear();
    final id = newUuid();
    final ended = nextWhere<ChatRunEnded>(
      chat.updates,
      (u) => u.run.runId == id,
    );
    await chat.send(text, idempotencyKey: id);
    return (await ended).run;
  }

  final plain = await ask('hello');
  final texts = updates.whereType<ChatRunText>().toList();
  checks.that(
    'plain text',
    plain.outcome is RunCompleted && plain.text.contains('hello'),
    plain.text,
  );
  // The end can bring the last words, so the parts may be shorter.
  final parts = texts.map((t) => t.appended).toList();
  checks.that(
    'every part of it was appended',
    parts.isNotEmpty &&
        !parts.contains(null) &&
        plain.text.startsWith(parts.join()),
    parts,
  );
  final again = await chat.send('hello', idempotencyKey: plain.runId);
  checks.that('the same message is known', again.wasRepeated);

  final denied = operator_.approvals.changes
      .where((list) => list.isNotEmpty)
      .first
      .then(
        (list) =>
            operator_.approvals.resolve(list.first, ApprovalDecision.deny),
      );
  final refused = await ask('[[approve]] please');
  await denied;
  checks.that(
    'a denied command',
    refused.tools.any((t) => !t.isRunning),
    refused.tools.map((t) => '${t.name}: ${t.output}').firstOrNull,
  );

  final requests = <ApprovalRequest>[];
  final allowed = operator_.approvals.changes
      .where((list) => list.isNotEmpty)
      .first
      .then((list) {
        requests.addAll(list);
        return operator_.approvals.resolve(
          list.first,
          ApprovalDecision.allowOnce,
        );
      });
  final approved = await ask('[[approve]] please');
  await allowed;
  checks.that('approval request', requests.length == 1, requests.first.command);
  checks.that(
    'an approved command',
    approved.tools.single.output.contains('approved') &&
        !approved.tools.single.isError,
    approved.tools.single.output,
  );
  checks.that('the answer uses it', approved.text.isNotEmpty, approved.text);
  checks.that('nothing waits any more', operator_.approvals.pending.isEmpty);

  await operator_.sessions.patch(
    key,
    const SessionPatch(
      model: SetTo('mock/mock-reasoning'),
      thinkingLevel: SetTo('medium'),
    ),
  );
  final reasoned = await ask('[[reason]] why');
  checks.that(
    'reasoning',
    reasoned.thinking.join().isNotEmpty,
    reasoned.thinking.join(' | '),
  );

  final id = newUuid();
  final ended = nextWhere<ChatRunEnded>(chat.updates, (u) => u.run.runId == id);
  final started = nextWhere<ChatRunText>(
    chat.updates,
    (u) => u.run.runId == id && u.run.text.length > 20,
  );
  await chat.send('[[slow]] a long story', idempotencyKey: id);
  await started;
  final clock = Stopwatch()..start();
  checks.that('abort accepted', await chat.abort(runId: id));
  final stopped = (await ended).run;
  checks.that(
    'aborted run',
    stopped.outcome is RunAborted && stopped.text.isNotEmpty,
    '${clock.elapsedMilliseconds} ms, kept "${stopped.text}"',
  );

  final small = SessionApi(connection).open(key, historyLimit: 2);
  final loaded = await nextWhere<ChatLoaded>(small.updates, (_) => true);
  final older = loaded.history.nextOffset;
  checks.that(
    'older entries',
    older != null && (await small.loadOlder(older)).messages.isNotEmpty,
    'offset $older of ${loaded.history.total}',
  );
  stdout.writeln('    ${loaded.history.messages.length} entries on the page');
  await small.close();
  await chat.close();
  await operator_.sessions.delete(key);
  await operator_.close();
  await connection.close();
});
