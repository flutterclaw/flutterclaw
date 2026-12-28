import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'support/lab.dart';

/// Conversations with a gateway that wants its access key.
///
/// Run with `dart run live/chat.dart [scenario ...]`.
Future<void> main(List<String> arguments) => runScenarios(arguments, {
  'tools': _tools,
  'approval': _approval,
  'clarify': _clarify,
  'clarify-batch': _clarifyBatch,
  'stop': _stop,
  'steer': _steer,
  'queue': _queue,
  'sessions': _sessions,
  'attachments': _attachments,
  'catalog': _catalog,
  'jobs': _jobs,
  'rest': _rest,
});

Future<void> _withChat(Future<void> Function(Chat chat) body) async {
  final remote = Lab.open();
  remote.connection.start();
  await remote.connection.whenConnected();
  final chat = await Chat.start(remote);
  try {
    await body(chat);
    final unknown = chat.events<UnknownEvent>().map((e) => e.type).toSet();
    expect(unknown.isEmpty, 'Unknown events: $unknown');
  } finally {
    await chat.end();
    await remote.close();
  }
}

Future<void> _tools() => _withChat((chat) async {
  final segments = SegmentAssembler();
  final done = await chat.turn('Look around [[tool]]');
  expect(done.outcome == 'completed', 'Ended with ${done.outcome}');
  final start = chat.events<ToolStartEvent>().first;
  final end = chat.events<ToolCompleteEvent>().first;
  expect(start.callId == end.callId, 'Tool start and end do not match');
  for (final delta in chat.events<MessageDeltaEvent>()) {
    final text = segments.add(delta);
    expect(text?.isIncomplete != true, 'A piece of text is missing');
  }
});

Future<void> _approval() => _withChat((chat) async {
  for (final choice in [ApprovalChoice.once, ApprovalChoice.deny]) {
    final victim = Directory('${Lab.workspace}/victim')
      ..createSync(recursive: true);
    File('${victim.path}/f').writeAsStringSync('x');
    final from = chat.log.length;
    await chat.say('[[danger]]');
    final prompt = (await chat.next<ApprovalRequestEvent>(from: from)).prompt;
    final accepted = await chat.remote.gateway.prompts.answerApproval(
      prompt,
      choice,
    );
    expect(accepted, 'The answer was not accepted');
    await chat.next<MessageCompleteEvent>(from: from);
    expect(
      File('${victim.path}/f').existsSync() == (choice == ApprovalChoice.deny),
      'The command did not follow the answer $choice',
    );
    expect(
      !await chat.remote.gateway.prompts.answerApproval(prompt, choice),
      'A second answer was accepted',
    );
  }
});

Future<void> _clarify() => _withChat((chat) async {
  final asked = chat.remote.connection.serverRequests.first..ignore();
  await chat.say('[[clarify]]');
  final prompt = (await asked.timeout(const Duration(seconds: 20))).prompt;
  if (prompt is! ClarifyPrompt) throw StateError('No question');
  final question = prompt.questions.first;
  expect(question.choices.isNotEmpty, 'No choices');
  await chat.remote.gateway.prompts.answerClarify(prompt, {
    question.id: question.choices.first.value,
  });
  final done = await chat.next<MessageCompleteEvent>();
  expect(done.outcome == 'completed', 'Ended with ${done.outcome}');
});

Future<void> _clarifyBatch() => _withChat((chat) async {
  final requests = chat.remote.connection.serverRequests;
  final asked = requests.first..ignore();
  await chat.say('[[clarify2]]');
  final request = await asked.timeout(const Duration(seconds: 20));
  final prompt = request.prompt;
  if (prompt is! ClarifyPrompt) throw StateError('Got ${request.method}');
  expect(prompt.questions.length == 2, 'Expected two questions');
  final prompts = chat.remote.gateway.prompts;
  final [first, second] = prompt.questions;
  final left = await prompts.lockAnswer(
    prompt,
    first.id,
    first.choices.first.value,
  );
  expect(left?.single == second.id, 'Left after the first answer: $left');
  final end = await prompts.lockAnswer(
    prompt,
    second.id,
    ClarifyQuestion.joinAnswers([
      for (final choice in second.choices) choice.value,
    ]),
  );
  expect(end?.isEmpty ?? false, 'Left after the last answer: $end');
  final done = await chat.next<MessageCompleteEvent>();
  expect(done.outcome == 'completed', 'Ended with ${done.outcome}');
  expect(!request.isOpen, 'The request is still open');
  final result = chat.events<ToolCompleteEvent>().single.resultObject;
  final sizes = result?.objects('responses').last['user_response'];
  expect(
    sizes is List && sizes.length == second.choices.length,
    'The agent got $sizes',
  );
});

Future<void> _stop() => _withChat((chat) async {
  await chat.say('[[slow]]');
  await chat.next<MessageDeltaEvent>();
  expect(await chat.remote.gateway.sessions.interrupt(chat.id), 'Not stopped');
  final done = await chat.next<MessageCompleteEvent>();
  expect(done.status == TurnStatus.interrupted, 'Ended with ${done.status}');
  expect(
    !await chat.remote.gateway.sessions.interrupt(chat.id),
    'An idle session was stopped',
  );
});

Future<void> _steer() => _withChat((chat) async {
  await chat.say('[[slowtool]]');
  await chat.next<ToolStartEvent>();
  final result = await chat.remote.gateway.prompts.steer(chat.id, 'Be brief');
  expect(result.delivered, 'Not delivered: ${result.reason}');
  await chat.next<MessageCompleteEvent>();
  final late = await chat.remote.gateway.prompts.steer(chat.id, 'Too late');
  expect(!late.delivered, 'Delivered without a turn');
});

Future<void> _queue() => _withChat((chat) async {
  final prompts = chat.remote.gateway.prompts;
  await chat.say('[[slow]]');
  await chat.next<MessageDeltaEvent>();
  final waiting = await chat.say('second');
  expect(waiting.disposition == SubmitDisposition.queued, 'Not queued');
  final id = waiting.admission!.id;
  final replaced = await prompts.replaceQueued(
    chat.id,
    id,
    'instead',
    submissionId: newUuid(),
  );
  expect(await prompts.cancelQueued(chat.id, replaced.id), 'Not cancelled');
  await chat.remote.gateway.sessions.interrupt(chat.id);
  await chat.next<MessageCompleteEvent>();
  final submission = newUuid();
  final one = await prompts.submit(chat.id, 'once', submissionId: submission);
  final two = await prompts.submit(chat.id, 'once', submissionId: submission);
  expect(one.admission?.id == two.admission?.id, 'Submitted twice');
  final from = chat.log.length;
  await chat.next<MessageCompleteEvent>(
    from: from == 0 ? 0 : from - 1,
    timeout: const Duration(seconds: 30),
    where: (event) => event.outcome == 'completed',
  );
  final receipt = await prompts.receipt(chat.id, one.admission!.id);
  expect(receipt.status == AdmissionStatus.finished, 'Receipt: $receipt');
});

Future<void> _sessions() => _withChat((chat) async {
  final sessions = chat.remote.gateway.sessions;
  await chat.turn('first message');
  await sessions.changes.rename(chat.id, 'Renamed ${newUuidHex()}');
  await sessions.changes.setFlags(chat.id, pinned: true);
  await sessions.changes.setModel(
    chat.id,
    model: 'mock-1',
    provider: 'custom:mock',
  );
  await sessions.changes.setReasoning(chat.id, 'low');
  await sessions.changes.setWorkspace(chat.id, Lab.workspace);
  final page = await sessions.transcript(chat.id, limit: 1);
  expect(page.messages.length == 1 && page.hasMore, 'Bad first page');
  final next = await sessions.transcript(
    chat.id,
    limit: 1,
    cursor: page.nextCursor,
  );
  expect(next.messages.single.role == 'user', 'Bad second page');
  final branch = await sessions.changes.branch(chat.id, title: 'Branch');
  final branched = branch.branchedSessionId!;
  await sessions.changes.archive(branched);
  await sessions.changes.delete(branched);
  final file = await sessions.export(chat.id);
  expect(file.content.contains('first message'), 'Bad export');
  await sessions.usage(chat.id);
  await sessions.contextBreakdown(chat.id);
  // Chats in the memory of the gateway are not in it, so it can be empty.
  final stored = await sessions.listStored(limit: 3);
  expect(stored.sessions.every((row) => row.id != chat.id), 'It is live');
  await sessions.changes.rewind(chat.id, rowId: next.messages.single.rowId!);
  final after = await sessions.transcript(chat.id);
  expect(after.messages.isEmpty, 'Rewind left ${after.messages.length} rows');
  expect(
    (await sessions.listLive()).any((row) => row.id == chat.id),
    'The session is not live',
  );
  await sessions.changes.delete(chat.id);
});

Future<void> _attachments() => _withChat((chat) async {
  final prompts = chat.remote.gateway.prompts;
  final image = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
    'WjR9awAAAABJRU5ErkJggg==',
  );
  final attached = await prompts.attachImage(
    chat.id,
    image,
    filename: 'dot.png',
  );
  final uploaded = await chat.remote.api.files.uploadImage(
    filename: 'dot "2".png',
    content: Stream.value(image),
    length: image.length,
    mimeType: 'image/png',
  );
  final from = chat.log.length;
  await prompts.submit(
    chat.id,
    'What is this?',
    submissionId: newUuid(),
    attachments: [attached, uploaded],
  );
  await chat.next<MessageCompleteEvent>(from: from);
  final text = utf8.encode('one\ntwo\n');
  final file = await chat.remote.api.files.uploadFile(
    filename: 'notes.txt',
    content: Stream.value(text),
    length: text.length,
    mimeType: 'text/plain',
  );
  final given = await prompts.attachUploaded(chat.id, file);
  expect(given.referenceText != null, 'No reference for the file');
  final download = await chat.remote.api.files.download(
    given.path,
    sessionId: chat.id,
  );
  final back = await utf8.decodeStream(download.content);
  expect(back == 'one\ntwo\n', 'Downloaded $back');
});

Future<void> _catalog() => _withChat((chat) async {
  final catalog = chat.remote.gateway.catalog;
  expect((await catalog.profiles()).isNotEmpty, 'No profiles');
  expect((await catalog.models()).providers.isNotEmpty, 'No models');
  expect((await catalog.commands()).commands.isNotEmpty, 'No commands');
  expect((await catalog.toolsets()).isNotEmpty, 'No tool sets');
  expect((await catalog.skillNames()).isNotEmpty, 'No skills');
  for (final typed in ['/st', '/lo', '/verbose \u{1F600} o', '/verbose o']) {
    final found = await catalog.completeCommand(typed);
    for (final item in found.items) {
      final text = typed.replaceRange(found.replaceFrom, null, item.text);
      expect(RegExp(r'^/\w').hasMatch(text), 'Completed $typed to $text');
    }
    expect(found.items.isNotEmpty || typed.contains('\u{1F600}'), typed);
  }
  await catalog.completePath('@', workspace: Lab.workspace);
  await catalog.mcpServers();
  await catalog.usageBars();
  expect(await catalog.isProviderConfigured(), 'No provider');
  final status = await catalog.runCommand(chat.id, '/status');
  expect(status.output?.isNotEmpty ?? false, 'No output of /status');
  await catalog.getConfig('reasoning', sessionId: chat.id);
});

Future<void> _jobs() => _withChat((chat) async {
  final rpc = chat.remote.gateway.automations;
  final job = await rpc.add(
    name: 'fc live',
    schedule: 'every 24h',
    prompt: 'Say hello',
  );
  expect((await rpc.jobs()).any((item) => item.id == job.id), 'Not listed');
  expect(!(await rpc.pause(job.id)).isEnabled, 'Not paused');
  expect((await rpc.resume(job.id)).isEnabled, 'Not resumed');
  await rpc.runNow(job.id, requestId: newUuid());
  await rpc.inbox();
  final rest = chat.remote.api.jobs;
  final changed = await rest.update(job.id, {'name': 'fc live 2'});
  expect(changed.name == 'fc live 2', 'Not changed');
  await rest.runs(job.id);
  await rest.delete(job.id);
  expect(!(await rest.list()).any((item) => item.id == job.id), 'Not deleted');
});

Future<void> _rest() => _withChat((chat) async {
  final api = chat.remote.api;
  await chat.turn('hello rest');
  final status = await chat.remote.status();
  expect(!status.requiresSignIn, 'Unexpected sign-in');
  await api.settings.me();
  final page = await api.sessions.messages(chat.id, limit: 1);
  expect(page.hasMore, 'No second page');
  final earlier = await api.sessions.messages(
    chat.id,
    limit: 1,
    before: page.nextCursor,
  );
  await api.sessions.message(chat.id, earlier.messages.single.rowId!);
  await api.sessions.edit(chat.id, title: 'By REST ${newUuidHex()}');
  await api.sessions.get(chat.id);
  expect((await api.sessions.list(limit: 5)).sessions.isNotEmpty, 'No list');
  final sidebar = await api.sessions.sidebar();
  await api.sessions.sidebar(etag: sidebar!.etag);
  await api.sessions.search('hello');
  await utf8.decodeStream((await api.sessions.export(chat.id)).stream!);
  await api.settings.profiles();
  await api.settings.config();
  await api.settings.configDefaults();
  await api.settings.activeModel();
  await api.settings.models();
  final skills = await api.settings.skills();
  await api.settings.skillContent(skills.first.name);
  await api.settings.toolsets();
  await api.settings.mcpServers();
  await api.settings.pendingMemories();
  await api.settings.usage();
  final workspace = await api.files.defaultWorkspace();
  final entries = await api.files.list(workspace);
  expect(entries.isNotEmpty, 'The workspace is empty');
  await api.sessions.delete(chat.id);
});
