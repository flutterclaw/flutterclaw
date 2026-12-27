import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'support.dart';

/// Opens a chat while a run is writing or working, on the connection that
/// started it and on a new one. Needs the scripted model of the test setup.
Future<void> main() => live('joining a run', (lab, checks) async {
  final connection = await lab.owner();
  final operator_ = OpenClawOperator(connection);
  final sessions = operator_.sessions;
  final key = await sessions.create(label: 'Join ${newUuid()}');
  final first = sessions.open(key);
  await nextWhere<ChatLoaded>(first.updates, (_) => true);

  final id = newUuid();
  final isWriting = nextWhere<ChatRunText>(
    first.updates,
    (u) => u.run.text.length > 20,
  );
  await first.send('[[slow]] a long story', idempotencyKey: id);
  await isWriting;

  final other = await lab.owner();
  final others = SessionApi(other);
  Future<void> join(String where, SessionApi sessions) async {
    final chat = sessions.open(key);
    await nextWhere<ChatLoaded>(chat.updates, (_) => true);
    for (var i = 0; i < 3; i++) {
      await nextWhere<ChatRunText>(chat.updates, (_) => true);
    }
    final [whole, joined] = [
      first,
      chat,
    ].map((c) => c.runs.single.text).toList();
    // Two connections need not be served at the same moment.
    final isSame = whole.startsWith(joined) || joined.startsWith(whole);
    checks.that('all text $where', joined.length > 20 && isSame, joined);
    await chat.close();
  }

  // Text that arrives while a chat loads is the hard case; many tries at
  // different moments make it likely.
  String? wrong;
  for (var i = 0; i < 25 && wrong == null; i++) {
    final chat = sessions.open(key);
    await nextWhere<ChatLoaded>(chat.updates, (_) => true);
    final [loaded, expected] = [chat, first].map(_textOf).toList();
    if (loaded != expected) wrong = 'loaded "$loaded", not "$expected"';
    await nextWhere<ChatRunText>(chat.updates, (_) => true);
    final [later, whole] = [chat, first].map(_textOf).toList();
    if (later != whole) wrong ??= 'went on "$later", not "$whole"';
    await chat.close();
    await Future<void>.delayed(Duration(milliseconds: 7 * i));
  }
  checks.that('no text is lost or repeated', wrong == null, wrong);
  await join('on the same connection', sessions);
  await join('on another connection', others);

  await first.abort(runId: id);
  final watcher = others.open(key);
  await nextWhere<ChatLoaded>(watcher.updates, (_) => true);
  final outputs = await _runCommand(operator_, first, watcher);
  for (final (i, who) in ['its own phone', 'another phone'].indexed) {
    // The gateway adds how long it took, if that was long.
    final isSeen = outputs[i].startsWith('done');
    checks.that('a command seen by $who', isSeen, outputs[i]);
  }

  await watcher.close();
  await first.close();
  await sessions.delete(key);
  await operator_.close();
  await other.close();
  await connection.close();
});

/// Lets [chat] ask for a command and lose its connection while that runs.
/// Returns what [chat] and [watcher] have seen of the output.
Future<List<String>> _runCommand(
  OpenClawOperator operator_,
  OpenClawChat chat,
  OpenClawChat watcher,
) async {
  final id = newUuid();
  final ends = [
    for (final c in [chat, watcher])
      nextWhere<ChatRunEnded>(c.updates, (u) => u.run.runId == id),
  ].wait;
  final allowed = decideNext(
    operator_.approvals,
    chat.key,
    ApprovalDecision.allowOnce,
  );
  await chat.send(
    '[[json:exec {"command":"sleep 8; echo done"}]]',
    idempotencyKey: id,
  );
  await allowed;
  final isBack = nextWhere<ChatLoaded>(chat.updates, (_) => true);
  operator_.connection
    ..suspend()
    ..resume();
  await isBack;
  return [
    for (final end in await ends)
      [for (final tool in end.run.tools) tool.output].join('; '),
  ];
}

String _textOf(OpenClawChat chat) => chat.runs.single.text;
