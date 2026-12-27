import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'support.dart';

/// Chats with plain text, a question on the side, reasoning, tools that need
/// approval, an abort and a new start. Needs the scripted model of the test
/// setup.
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

  final aside = await ask('/btw what is it');
  checks.that(
    'a question on the side',
    aside.sideQuestion == 'what is it' && aside.text.isNotEmpty,
    aside.text,
  );

  final approvals = operator_.approvals;
  final denied = decideNext(approvals, key, ApprovalDecision.deny);
  final refused = await ask('[[approve]] please');
  await denied;
  checks.that(
    'a denied command',
    refused.tools.any((t) => !t.isRunning),
    refused.tools.map((t) => '${t.name}: ${t.output}').firstOrNull,
  );

  final allowed = decideNext(approvals, key, ApprovalDecision.allowOnce);
  final approved = await ask('[[approve]] please');
  final command = (await allowed).command;
  checks.that('approval request', command != null, command);
  checks.that(
    'an approved command',
    approved.tools.single.output.contains('approved') &&
        !approved.tools.single.isError,
    approved.tools.single.output,
  );
  checks.that('the answer uses it', approved.text.isNotEmpty, approved.text);

  final change = decideNext(approvals, key, ApprovalDecision.deny);
  final unchanged = await ask(
    r'[[json:openclaw {"message":"config set ui.seamColor \"#00AA00\""}]]',
  );
  checks.that(
    'a denied change of the settings',
    (await change).kind == ApprovalKind.systemAgent &&
        unchanged.tools.single.output.contains('No change'),
    unchanged.tools.single.output,
  );
  checks.that(
    'nothing waits any more',
    approvals.pending.every((a) => a.sessionKey != key),
  );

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

  final small = operator_.sessions.open(key, historyLimit: 2);
  final loaded = await nextWhere<ChatLoaded>(small.updates, (_) => true);
  final older = loaded.history.nextOffset;
  checks.that(
    'older entries',
    older != null && (await small.loadOlder(older)).messages.isNotEmpty,
    'offset $older of ${loaded.history.total}',
  );
  stdout.writeln('    ${loaded.history.messages.length} entries on the page');
  await small.close();

  Future<List<String>> loadedAgain() async => (await nextWhere<ChatLoaded>(
    chat.updates,
    (_) => true,
  )).history.messages.map((m) => m.kind ?? m.text).toList();
  final afterCommand = loadedAgain();
  await chat.send('/new');
  final fresh = await afterCommand;
  checks.that('starting over by a command', !fresh.contains('hello'), fresh);
  final afterReset = loadedAgain();
  await operator_.sessions.reset(key);
  final empty = await afterReset;
  checks.that('starting over by a button', !empty.contains('/new'), empty);
  await chat.close();
  await operator_.sessions.delete(key);
  await operator_.close();
  await connection.close();
});
