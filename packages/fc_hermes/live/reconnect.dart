import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'support/lab.dart';
import 'support/tcp_cut.dart';

/// Lost connections during a turn, against a real gateway.
///
/// Run with `dart run live/reconnect.dart [scenario ...]`.
Future<void> main(List<String> arguments) => runScenarios(arguments, {
  'replay': _replay,
  'missed-everything': _missedEverything,
  'open-approval': _openApproval,
  'retried-submit': _retriedSubmit,
  'restart': _restart,
  'crash': _crash,
  'silence': _silence,
});

Future<void> _withLine(
  Future<void> Function(HermesRemote remote, CuttableLine line) body,
) async {
  final line = await CuttableLine.to(9120);
  final remote = HermesRemote(
    address: GatewayAddress.parse('http://127.0.0.1:${line.port}'),
    credentials: MemoryCredentialStore(AccessKeyCredentials(Lab.accessKey)),
    identity: const HermesClientIdentity(version: '2.0.0'),
    httpClient: Lab.client(),
  );
  remote.connection.start();
  try {
    await remote.connection.whenConnected();
    await body(remote, line);
  } finally {
    await remote.close();
    await line.close();
  }
}

/// The streamed text of the log must be the whole answer, without a gap or a
/// repetition, although the connection was away in the middle.
Future<void> _replay() => _withLine((remote, line) async {
  final chat = await Chat.start(remote);
  await chat.say('[[slow]]');
  await chat.next<MessageDeltaEvent>();
  line.cut();
  await remote.connection.states.firstWhere((s) => s is HermesRetrying);
  await Future<void>.delayed(const Duration(seconds: 1));
  line.restore();
  final done = await chat.next<MessageCompleteEvent>();
  final assembler = SegmentAssembler();
  final texts = <int, String>{};
  for (final delta in chat.events<MessageDeltaEvent>()) {
    final text = assembler.add(delta);
    if (text == null) continue;
    expect(!text.isIncomplete, 'A gap in the text');
    texts[text.segment] = text.text;
  }
  expect(
    done.text.contains(texts.values.last) || texts.values.last == done.text,
    'The stream does not match the answer',
  );
  final sequences = [for (final frame in chat.log) ?frame.sequence];
  for (var i = 1; i < sequences.length; i++) {
    expect(sequences[i] > sequences[i - 1], 'Out of order: $sequences');
  }
  expect(chat.log.any((frame) => frame.isReplayed), 'Nothing was replayed');
  final snapshots = chat.events<SessionSnapshotEvent>();
  expect(snapshots.any((s) => s.isContinuation), 'No continuation');
  expect(chat.events<SessionReplayGapEvent>().isEmpty, 'A gap was reported');
});

Future<void> _missedEverything() => _withLine((remote, line) async {
  final chat = await Chat.start(remote);
  await chat.say('quick question');
  line.cut();
  await Future<void>.delayed(const Duration(seconds: 3));
  final from = chat.log.length;
  line.restore();
  remote.connection.retryNow();
  await chat.next<SessionSnapshotEvent>(from: from);
  await chat.next<MessageCompleteEvent>();
  final transcript = await remote.gateway.sessions.transcript(chat.id);
  expect(transcript.messages.length == 2, 'The turn did not finish');
});

Future<void> _openApproval() => _withLine((remote, line) async {
  final chat = await Chat.start(remote);
  await chat.say('[[danger]]');
  await chat.next<ApprovalRequestEvent>();
  line.cut();
  await remote.connection.states.firstWhere((s) => s is HermesRetrying);
  final from = chat.log.length;
  line.restore();
  final snapshot = await chat.next<SessionSnapshotEvent>(from: from);
  final prompt = snapshot.snapshot.prompts.whereType<ApprovalPrompt>().single;
  expect(
    await remote.gateway.prompts.answerApproval(prompt, ApprovalChoice.deny),
    'The answer after the reconnect was not accepted',
  );
  await chat.next<MessageCompleteEvent>();
});

/// The answer to a submit is lost, so the client sends it again.
Future<void> _retriedSubmit() => _withLine((remote, line) async {
  final chat = await Chat.start(remote);
  final id = newUuid();
  final first = remote.gateway.prompts.submit(
    chat.id,
    'only once',
    submissionId: id,
  );
  await Future<void>.delayed(const Duration(milliseconds: 3));
  line.cut();
  try {
    await first;
  } on HermesFailure {
    // Expected: whether it arrived is unknown.
  }
  if (remote.connection.state is HermesConnected) {
    await remote.connection.states.firstWhere((s) => s is! HermesConnected);
  }
  line.restore();
  remote.connection.retryNow();
  await remote.connection.whenConnected();
  await remote.gateway.prompts.submit(chat.id, 'only once', submissionId: id);
  await chat.next<MessageCompleteEvent>();
  final transcript = await remote.gateway.sessions.transcript(chat.id);
  final prompts = transcript.messages.where((m) => m.role == 'user');
  expect(prompts.length == 1, 'The prompt is there ${prompts.length} times');
});

/// The line dies without a word while the phone is in a pocket. It is noticed
/// when the user looks at the chat again.
Future<void> _silence() => _withLine((remote, line) async {
  final chat = await Chat.start(remote);
  await chat.say('[[slow]]');
  await chat.next<MessageDeltaEvent>();
  remote.connection.isAttentive = false;
  line.silence();
  await Future<void>.delayed(const Duration(seconds: 1));
  final watch = Stopwatch()..start();
  remote.connection.isAttentive = true;
  await remote.connection.states.firstWhere((s) => s is! HermesConnected);
  await remote.connection.whenConnected();
  stdout.writeln('      back after ${watch.elapsedMilliseconds} ms');
  final done = await chat.next<MessageCompleteEvent>();
  expect(done.status == TurnStatus.complete, 'Ended with ${done.outcome}');
  final sequences = [for (final frame in chat.log) ?frame.sequence];
  expect(sequences.toSet().length == sequences.length, 'Repeated events');
});

Future<void> _restartGateway() async {
  for (final command in ['gw-stop', 'gw-start']) {
    final result = await Process.run('${Lab.folder}/bin/lab.sh', [
      command,
      'home',
    ]);
    expect(result.exitCode == 0, '$command: ${result.stderr}');
  }
}

/// The gateway is killed in the middle of a turn. It takes the turn up again by
/// itself, and the client has to follow.
Future<void> _crash() async {
  final remote = Lab.open();
  remote.connection.start();
  try {
    await remote.connection.whenConnected();
    final chat = await Chat.start(remote);
    await chat.turn('before the crash');
    await chat.say('[[slow]]');
    await chat.next<MessageDeltaEvent>();
    final from = chat.log.length;
    final pid = File('${Lab.folder}/logs/gateway-home.pid').readAsStringSync();
    Process.killPid(int.parse(pid.trim()), ProcessSignal.sigkill);
    await remote.connection.states.firstWhere((s) => s is HermesRetrying);
    await _restartGateway();
    await remote.connection.whenConnected();
    final back = await chat.next<SessionSnapshotEvent>(from: from);
    expect(!back.isContinuation, 'The events before the crash still count');
    expect(back.snapshot.isRunning, 'The turn was lost');
    final resumed = await chat.next<MessageCompleteEvent>(from: from);
    expect(resumed.text.endsWith('word200'), 'Answer: ${resumed.text}');
    final done = await chat.turn('after the crash');
    expect(done.text.contains('after the crash'), 'Answer: ${done.text}');
  } finally {
    await remote.close();
  }
}

/// The gateway itself restarts. Its numbering of events starts over, and the
/// session must go on all the same.
Future<void> _restart() async {
  final remote = Lab.open();
  remote.connection.start();
  try {
    await remote.connection.whenConnected();
    final chat = await Chat.start(remote);
    await chat.turn('before the restart');
    final epoch = remote.connection.ready?.replayEpoch;
    await _restartGateway();
    await remote.connection.whenConnected();
    expect(remote.connection.ready?.replayEpoch != epoch, 'Same epoch');
    final done = await chat.turn('after the restart');
    expect(done.status == TurnStatus.complete, 'Ended with ${done.outcome}');
    final transcript = await remote.gateway.sessions.transcript(chat.id);
    expect(transcript.messages.length == 4, 'The transcript is incomplete');
  } finally {
    await remote.close();
  }
}
