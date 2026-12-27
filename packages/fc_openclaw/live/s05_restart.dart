import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'support.dart';

/// Restarts the gateway in the middle of a run. `OPENCLAW_STOP` and
/// `OPENCLAW_START` are the commands to do it.
Future<void> main() => live('restart', (lab, checks) async {
  final stop = Platform.environment['OPENCLAW_STOP']!;
  final start = Platform.environment['OPENCLAW_START']!;
  final connection = await lab.owner();
  final operator_ = OpenClawOperator(connection);
  final key = await operator_.sessions.create(label: 'Restart ${newUuid()}');
  final chat = operator_.sessions.open(key);
  final updates = <ChatUpdate>[];
  chat.updates.listen(updates.add);
  final states = <ConnectionStatus>[];
  connection.statusChanges.listen(states.add);
  await nextWhere<ChatLoaded>(chat.updates, (_) => true);

  final writing = nextWhere<ChatRunText>(chat.updates, (_) => true);
  final receipt = await chat.send('[[slow]] a long story');
  await writing;
  updates.clear();

  final waiting = untilStatus<ConnectionWaiting>(connection);
  final stopping = Process.run(stop, const []);
  final cause = (await waiting).cause;
  checks.that('the phone knows of the restart', true, cause);
  await stopping;

  // Sent while nobody is there; must arrive exactly once.
  final sending = chat.send('are you back?');
  final clock = Stopwatch()..start();
  final started = await Process.run(start, const []);
  checks.that('gateway started', started.exitCode == 0, started.stdout);
  await connection.whenReady();
  checks.that(
    'connected again',
    true,
    '${clock.elapsedMilliseconds} ms after the start command, '
        '${states.whereType<ConnectionOpening>().length} attempts',
  );
  final second = await sending;
  if (!updates.any((u) => u is ChatRunEnded && u.run.runId == second.runId)) {
    await nextWhere<ChatRunEnded>(
      chat.updates,
      (u) => u.run.runId == second.runId,
    );
  }
  checks.that('the chat was loaded again', updates.any((u) => u is ChatLoaded));
  final first = updates.whereType<ChatRunEnded>().where(
    (u) => u.run.runId == receipt.runId,
  );
  checks.that(
    'the interrupted run has ended on screen',
    first.isNotEmpty || !chat.runs.any((r) => r.runId == receipt.runId),
    first.map((u) => u.run.outcome).firstOrNull,
  );

  final history = await chat.loadOlder(0);
  final copies = history.messages.where(
    (m) =>
        m.role == ChatRole.user &&
        m.parts.whereType<TextPart>().any((p) => p.text == 'are you back?'),
  );
  checks.that(
    'the message sent meanwhile is there once',
    copies.length == 1,
    '${copies.length} of ${history.messages.length} entries',
  );
  await chat.close();
  await operator_.close();
  await connection.close();
});
